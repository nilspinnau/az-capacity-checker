#!/usr/bin/env bash
# =============================================================================
# deploy.sh – Deploy Azure SKU Availability Alert
#
# Runs tests, terraform apply, uploads the SKU config blob, and deploys the
# Function App code.  When the storage account is fully private
# (networking enabled, no allowed_ips), public access is temporarily
# enabled for the blob upload and then disabled again.
#
# Execution order:
#   1. Python unit tests       (fast, no infra needed)
#   2. Terraform tests         (plan-level mock tests)
#   3. Terraform apply         (provision infrastructure)
#   4. Upload config + deploy  (blob + function code)
#   5. Python integration tests (validate live infra)
#
# Usage:
#   ./deploy.sh -f vars.02-standalone-vnet.tfvars
#   ./deploy.sh -f vars.02-standalone-vnet.tfvars -a
#   ./deploy.sh -f vars.02-standalone-vnet.tfvars -d -a
#   ./deploy.sh -f vars.02-standalone-vnet.tfvars -s
#   ./deploy.sh -f vars.02-standalone-vnet.tfvars -t      # skip all tests
#
# Options:
#   -f FILE   Path to the .tfvars file (required)
#   -c FILE   Path to the SKU config JSON (default: sku_config.json)
#   -a        Auto-approve Terraform (skip prompt)
#   -d        Destroy infrastructure instead of deploying
#   -s        Skip Terraform, only deploy config + function code
#   -t        Skip all tests (unit, terraform, integration)
# =============================================================================
set -euo pipefail

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
VAR_FILE=""
CONFIG_FILE="sku_config.json"
AUTO_APPROVE=false
DESTROY=false
SKIP_TERRAFORM=false
SKIP_TESTS=false
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
step()  { printf '\n\033[36m>> %s\033[0m\n' "$1"; }
ok()    { printf '   \033[32m%s\033[0m\n' "$1"; }
warn()  { printf '   \033[33m%s\033[0m\n' "$1"; }
die()   { printf '\033[31mERROR: %s\033[0m\n' "$1" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Parse arguments
# ---------------------------------------------------------------------------
while getopts "f:c:adst" opt; do
    case $opt in
        f) VAR_FILE="$OPTARG" ;;
        c) CONFIG_FILE="$OPTARG" ;;
        a) AUTO_APPROVE=true ;;
        d) DESTROY=true ;;
        s) SKIP_TERRAFORM=true ;;
        t) SKIP_TESTS=true ;;
        *) die "Unknown option: -$opt" ;;
    esac
done

# ---------------------------------------------------------------------------
# Pre-flight checks
# ---------------------------------------------------------------------------
step "Pre-flight checks"

[[ -z "$VAR_FILE" ]] && die "Var file is required (-f FILE)"
[[ ! -f "$VAR_FILE" ]] && die "Var file not found: $VAR_FILE"
[[ "$DESTROY" == false && ! -f "$CONFIG_FILE" ]] && die "Config file not found: $CONFIG_FILE"

for tool in terraform az func; do
    command -v "$tool" >/dev/null 2>&1 || die "Required tool not found: $tool"
done
ok "All tools available, files exist"

# ---------------------------------------------------------------------------
# Step 1: Python unit tests (fast gate – no infra needed)
# ---------------------------------------------------------------------------
if [[ "$SKIP_TESTS" == false ]]; then
    step "Python unit tests"
    python -m pytest tests/unit -v
    ok "All Python unit tests passed"
fi

# ---------------------------------------------------------------------------
# Terraform init
# ---------------------------------------------------------------------------
step "Terraform init"
terraform init -input=false

# ---------------------------------------------------------------------------
# Step 2: Terraform tests (plan-level mock tests)
# ---------------------------------------------------------------------------
if [[ "$SKIP_TESTS" == false ]]; then
    step "Terraform tests"
    terraform test
    ok "All Terraform tests passed"
fi

# ---------------------------------------------------------------------------
# Step 3: Terraform apply / destroy
# ---------------------------------------------------------------------------
if [[ "$SKIP_TERRAFORM" == false ]]; then
    if [[ "$DESTROY" == true ]]; then
        step "Terraform destroy"
        tf_args=("destroy" "-var-file=$VAR_FILE")
        [[ "$AUTO_APPROVE" == true ]] && tf_args+=("-auto-approve")
        terraform "${tf_args[@]}"
        ok "Infrastructure destroyed"
        exit 0
    fi

    step "Terraform apply"
    tf_args=("apply" "-var-file=$VAR_FILE")
    [[ "$AUTO_APPROVE" == true ]] && tf_args+=("-auto-approve")
    terraform "${tf_args[@]}"
    ok "Infrastructure deployed"
fi

# ---------------------------------------------------------------------------
# Read Terraform outputs
# ---------------------------------------------------------------------------
step "Reading Terraform outputs"
STORAGE_ACCOUNT=$(terraform output -raw storage_account_name)
CONTAINER_NAME=$(terraform output -raw config_container_name)
FUNCTION_APP=$(terraform output -raw function_app_name)
IS_PRIVATE=$(terraform output -raw networking_enabled)
RESOURCE_GROUP=$(terraform output -raw resource_group_name)

ok "Storage account : $STORAGE_ACCOUNT"
ok "Config container: $CONTAINER_NAME"
ok "Function app    : $FUNCTION_APP"
ok "Storage private : $IS_PRIVATE"

# ---------------------------------------------------------------------------
# Temporarily enable public access on private resources
# (needed for blob upload, function deploy, and integration tests)
# ---------------------------------------------------------------------------
REOPENED_STORAGE=false
REOPENED_EVENTGRID=false
REOPENED_FUNCTIONAPP=false
EVENTGRID_TOPIC_NAME=""

if [[ "$IS_PRIVATE" == "true" ]]; then
    step "Temporarily enabling public access on private resources"
    EVENTGRID_TOPIC_ID=$(terraform output -raw eventgrid_topic_id)
    EVENTGRID_TOPIC_NAME="${EVENTGRID_TOPIC_ID##*/}"

    az storage account update \
        --name "$STORAGE_ACCOUNT" \
        --resource-group "$RESOURCE_GROUP" \
        --public-network-access Enabled \
        --output none
    REOPENED_STORAGE=true
    ok "Storage public access enabled"

    if az eventgrid topic update \
        --name "$EVENTGRID_TOPIC_NAME" \
        --resource-group "$RESOURCE_GROUP" \
        --public-network-access enabled \
        --output none 2>/dev/null; then
        REOPENED_EVENTGRID=true
        ok "Event Grid public access enabled"
    else
        warn "Failed to enable public access on Event Grid (non-fatal)"
    fi

    if az resource update \
        --resource-group "$RESOURCE_GROUP" \
        --name "$FUNCTION_APP" \
        --resource-type "Microsoft.Web/sites" \
        --set properties.publicNetworkAccess=Enabled \
        --output none 2>/dev/null; then
        REOPENED_FUNCTIONAPP=true
        ok "Function App public access enabled"
    else
        warn "Failed to enable public access on Function App (non-fatal)"
    fi

    warn "Waiting 10s for propagation..."
    sleep 10
fi

# ---------------------------------------------------------------------------
# Cleanup function – re-lock private resources
# ---------------------------------------------------------------------------
cleanup() {
    if [[ "$REOPENED_STORAGE" == true ]]; then
        step "Disabling public access on storage account"
        if az storage account update \
            --name "$STORAGE_ACCOUNT" \
            --resource-group "$RESOURCE_GROUP" \
            --public-network-access Disabled \
            --output none 2>/dev/null; then
            ok "Storage public access disabled"
        else
            warn "WARNING: Failed to re-disable storage public access. Run manually:"
            warn "  az storage account update --name $STORAGE_ACCOUNT --resource-group $RESOURCE_GROUP --public-network-access Disabled"
        fi
    fi
    if [[ "$REOPENED_EVENTGRID" == true ]]; then
        step "Disabling public access on Event Grid topic"
        if az eventgrid topic update \
            --name "$EVENTGRID_TOPIC_NAME" \
            --resource-group "$RESOURCE_GROUP" \
            --public-network-access disabled \
            --output none 2>/dev/null; then
            ok "Event Grid public access disabled"
        else
            warn "WARNING: Failed to re-disable Event Grid public access. Run manually:"
            warn "  az eventgrid topic update --name $EVENTGRID_TOPIC_NAME --resource-group $RESOURCE_GROUP --public-network-access disabled"
        fi
    fi
    if [[ "$REOPENED_FUNCTIONAPP" == true ]]; then
        step "Disabling public access on Function App"
        if az resource update \
            --resource-group "$RESOURCE_GROUP" \
            --name "$FUNCTION_APP" \
            --resource-type "Microsoft.Web/sites" \
            --set properties.publicNetworkAccess=Disabled \
            --output none 2>/dev/null; then
            ok "Function App public access disabled"
        else
            warn "WARNING: Failed to re-disable Function App public access. Run manually:"
            warn "  az resource update --resource-group $RESOURCE_GROUP --name $FUNCTION_APP --resource-type Microsoft.Web/sites --set properties.publicNetworkAccess=Disabled"
        fi
    fi
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Step 4a: Upload SKU config blob
# ---------------------------------------------------------------------------
step "Uploading SKU config blob"
az storage blob upload \
    --account-name "$STORAGE_ACCOUNT" \
    --container-name "$CONTAINER_NAME" \
    --name "sku_config.json" \
    --file "$CONFIG_FILE" \
    --auth-mode login \
    --overwrite \
    --output none
ok "sku_config.json uploaded"

# ---------------------------------------------------------------------------
# Step 4b: Deploy Function App code
# ---------------------------------------------------------------------------
step "Deploying Function App code"
pushd "$SCRIPT_DIR/capacity_checker" > /dev/null
func azure functionapp publish "$FUNCTION_APP" --python --build remote --nozip --force
popd > /dev/null
ok "Function code deployed"

printf '\n\033[32m== Deployment complete ==\033[0m\n'

# ---------------------------------------------------------------------------
# Step 5: Python integration tests (validate live infra)
# ---------------------------------------------------------------------------
if [[ "$SKIP_TESTS" == false ]]; then
    step "Exporting Terraform outputs for integration tests"
    terraform output -json > "$SCRIPT_DIR/tests/integration/tf_output.json"
    ok "tf_output.json written"

    # Assign temporary RBAC roles to the current user for integration tests
    step "Assigning temporary RBAC roles for integration tests"
    CURRENT_USER_ID=$(az ad signed-in-user show --query id -o tsv)
    DCR_IMMUTABLE_ID=$(terraform output -raw dcr_immutable_id)
    STORAGE_ID=$(az storage account show --name "$STORAGE_ACCOUNT" --resource-group "$RESOURCE_GROUP" --query id -o tsv)
    EVENTGRID_TOPIC_ID=$(terraform output -raw eventgrid_topic_id)
    DCR_RESOURCE_ID=$(az resource list --resource-group "$RESOURCE_GROUP" \
        --resource-type "Microsoft.Insights/dataCollectionRules" --query "[0].id" -o tsv)

    ROLES_ADDED=()
    assign_role_if_missing() {
        local role="$1" scope="$2"
        local result
        # Always attempt to create – handles "already exists" gracefully.
        # Avoids `az role assignment list --role` which crashes on some role names
        # due to an Azure CLI bug (ValueError: No value for given attribute).
        result=$(az role assignment create --assignee "$CURRENT_USER_ID" --role "$role" --scope "$scope" --output none 2>&1) && {
            ROLES_ADDED+=("$role|$scope")
            ok "Assigned: $role"
        } || {
            if echo "$result" | grep -qi 'RoleAssignmentExists\|already exists'; then
                ok "Already has: $role"
            else
                warn "Failed to assign: $role (non-fatal)"
            fi
        }
    }

    assign_role_if_missing "Monitoring Metrics Publisher" "$DCR_RESOURCE_ID"
    assign_role_if_missing "EventGrid Data Sender" "$EVENTGRID_TOPIC_ID"
    assign_role_if_missing "Storage Blob Data Reader" "$STORAGE_ID"
    assign_role_if_missing "Storage Table Data Contributor" "$STORAGE_ID"

    if [[ ${#ROLES_ADDED[@]} -gt 0 ]]; then
        warn "Waiting 120s for RBAC propagation..."
        sleep 120
    fi

    # Override cleanup to also remove temporary roles
    cleanup_with_roles() {
        # Remove temporary role assignments
        if [[ ${#ROLES_ADDED[@]} -gt 0 ]]; then
            step "Removing temporary RBAC roles"
            for entry in "${ROLES_ADDED[@]}"; do
                local role="${entry%%|*}"
                local scope="${entry#*|}"
                az role assignment delete --assignee "$CURRENT_USER_ID" --role "$role" --scope "$scope" --output none 2>/dev/null
                ok "Removed: $role"
            done
        fi
        # Run original cleanup (re-lock private resources)
        cleanup
    }
    trap cleanup_with_roles EXIT

    step "Python integration tests"
    if python -m pytest tests/integration -v; then
        ok "All Python integration tests passed"
    else
        warn "Some Python integration tests failed (non-fatal)"
    fi
fi
