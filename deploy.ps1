<#
.SYNOPSIS
    Deploy the Azure SKU Availability Alert infrastructure and application code.

.DESCRIPTION
    Runs tests, terraform apply, uploads the SKU config blob, and deploys the
    Function App code.  When the storage account is fully private
    (networking enabled, no allowed_ips), public access is temporarily
    enabled for the blob upload and then disabled again.

    Execution order:
      1. Python unit tests       (fast, no infra needed)
      2. Terraform tests         (plan-level mock tests)
      3. Terraform apply         (provision infrastructure)
      4. Upload config + deploy  (blob + function code)
      5. Python integration tests (validate live infra)

.PARAMETER VarFile
    Path to the .tfvars file (e.g. vars.02-standalone-vnet.tfvars).

.PARAMETER ConfigFile
    Path to the SKU config JSON file (default: sku_config.json).

.PARAMETER AutoApprove
    Skip the Terraform approval prompt.

.PARAMETER Destroy
    Destroy infrastructure instead of deploying.

.PARAMETER SkipTerraform
    Skip terraform apply and only deploy config + function code.

.PARAMETER SkipTests
    Skip all tests (unit, terraform, integration).

.EXAMPLE
    .\deploy.ps1 -VarFile vars.02-standalone-vnet.tfvars
    .\deploy.ps1 -VarFile vars.02-standalone-vnet.tfvars -AutoApprove
    .\deploy.ps1 -VarFile vars.02-standalone-vnet.tfvars -Destroy -AutoApprove
    .\deploy.ps1 -VarFile vars.02-standalone-vnet.tfvars -SkipTerraform
    .\deploy.ps1 -VarFile vars.02-standalone-vnet.tfvars -SkipTests
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$VarFile,

    [string]$ConfigFile = "sku_config.json",

    [switch]$AutoApprove,

    [switch]$Destroy,

    [switch]$SkipTerraform,

    [switch]$SkipTests
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Write-Step { param([string]$Message) Write-Host "`n>> $Message" -ForegroundColor Cyan }
function Write-Ok   { param([string]$Message) Write-Host "   $Message" -ForegroundColor Green }
function Write-Warn { param([string]$Message) Write-Host "   $Message" -ForegroundColor Yellow }

# ---------------------------------------------------------------------------
# Pre-flight checks
# ---------------------------------------------------------------------------
Write-Step "Pre-flight checks"

if (-not (Test-Path $VarFile)) { throw "Var file not found: $VarFile" }
if (-not $Destroy -and -not (Test-Path $ConfigFile)) { throw "Config file not found: $ConfigFile" }

foreach ($tool in @("terraform", "az", "func")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "Required tool not found: $tool"
    }
}
Write-Ok "All tools available, files exist"

# ---------------------------------------------------------------------------
# Step 1: Python unit tests (fast gate – no infra needed)
# ---------------------------------------------------------------------------
if (-not $SkipTests) {
    Write-Step "Python unit tests"
    python -m pytest tests/unit -v
    if ($LASTEXITCODE -ne 0) { throw "Python unit tests failed" }
    Write-Ok "All Python unit tests passed"
}

# ---------------------------------------------------------------------------
# Terraform init
# ---------------------------------------------------------------------------
Write-Step "Terraform init"
terraform init -input=false
if ($LASTEXITCODE -ne 0) { throw "terraform init failed" }

# ---------------------------------------------------------------------------
# Step 2: Terraform tests (plan-level mock tests)
# ---------------------------------------------------------------------------
if (-not $SkipTests) {
    Write-Step "Terraform tests"
    terraform test
    if ($LASTEXITCODE -ne 0) { throw "Terraform tests failed" }
    Write-Ok "All Terraform tests passed"
}

# ---------------------------------------------------------------------------
# Step 3: Terraform apply / destroy
# ---------------------------------------------------------------------------
if (-not $SkipTerraform) {
    if ($Destroy) {
        Write-Step "Terraform destroy"
        $args_ = @("destroy", "-var-file=$VarFile")
        if ($AutoApprove) { $args_ += "-auto-approve" }
        terraform @args_
        if ($LASTEXITCODE -ne 0) { throw "terraform destroy failed" }
        Write-Ok "Infrastructure destroyed"
        exit 0
    }

    Write-Step "Terraform apply"
    $args_ = @("apply", "-var-file=$VarFile")
    if ($AutoApprove) { $args_ += "-auto-approve" }
    terraform @args_
    if ($LASTEXITCODE -ne 0) { throw "terraform apply failed" }
    Write-Ok "Infrastructure deployed"
}

# ---------------------------------------------------------------------------
# Read Terraform outputs
# ---------------------------------------------------------------------------
Write-Step "Reading Terraform outputs"
$storageAccount   = terraform output -raw storage_account_name
$containerName    = terraform output -raw config_container_name
$functionAppName  = terraform output -raw function_app_name
$isPrivate        = (terraform output -raw networking_enabled) -eq "true"

Write-Ok "Storage account : $storageAccount"
Write-Ok "Config container: $containerName"
Write-Ok "Function app    : $functionAppName"
Write-Ok "Storage private : $isPrivate"

# ---------------------------------------------------------------------------
# Temporarily enable public access on private resources
# (needed for blob upload, function deploy, and integration tests)
# ---------------------------------------------------------------------------
$reopenedStorage = $false
$reopenedEventGrid = $false
$reopenedFunctionApp = $false
$resourceGroup = terraform output -raw resource_group_name

if ($isPrivate) {
    Write-Step "Temporarily enabling public access on private resources"
    $eventGridTopicId = terraform output -raw eventgrid_topic_id
    $eventGridTopicName = ($eventGridTopicId -split '/')[-1]

    az storage account update `
        --name $storageAccount `
        --resource-group $resourceGroup `
        --public-network-access Enabled `
        --output none
    if ($LASTEXITCODE -ne 0) { throw "Failed to enable public access on storage" }
    $reopenedStorage = $true
    Write-Ok "Storage public access enabled"

    az eventgrid topic update `
        --name $eventGridTopicName `
        --resource-group $resourceGroup `
        --public-network-access enabled `
        --output none
    if ($LASTEXITCODE -ne 0) { Write-Warn "Failed to enable public access on Event Grid (non-fatal)" }
    else {
        $reopenedEventGrid = $true
        Write-Ok "Event Grid public access enabled"
    }

    az resource update `
        --resource-group $resourceGroup `
        --name $functionAppName `
        --resource-type "Microsoft.Web/sites" `
        --set properties.publicNetworkAccess=Enabled `
        --output none
    if ($LASTEXITCODE -ne 0) { Write-Warn "Failed to enable public access on Function App (non-fatal)" }
    else {
        $reopenedFunctionApp = $true
        Write-Ok "Function App public access enabled"
    }

    Write-Warn "Waiting 10s for propagation..."
    Start-Sleep -Seconds 10
}

try {
    # -----------------------------------------------------------------------
    # Step 4a: Upload SKU config blob
    # -----------------------------------------------------------------------
    Write-Step "Uploading SKU config blob"
    az storage blob upload `
        --account-name $storageAccount `
        --container-name $containerName `
        --name "sku_config.json" `
        --file $ConfigFile `
        --auth-mode login `
        --overwrite `
        --output none
    if ($LASTEXITCODE -ne 0) { throw "Blob upload failed" }
    Write-Ok "sku_config.json uploaded"

    # -----------------------------------------------------------------------
    # Step 4b: Deploy Function App code
    # -----------------------------------------------------------------------
    Write-Step "Deploying Function App code"
    Push-Location "$PSScriptRoot\capacity_checker"
    try {
        func azure functionapp publish $functionAppName --python --build remote --nozip --force
        if ($LASTEXITCODE -ne 0) { throw "Function deploy failed" }
    }
    finally { Pop-Location }
    Write-Ok "Function code deployed"

    Write-Host "`n== Deployment complete ==" -ForegroundColor Green

    # -----------------------------------------------------------------------
    # Step 5: Python integration tests (validate live infra)
    # -----------------------------------------------------------------------
    if (-not $SkipTests) {
        Write-Step "Exporting Terraform outputs for integration tests"
        $jsonOut = terraform output -json | Out-String
        # Write without BOM (PS 5.1 -Encoding UTF8 adds a BOM that breaks Python json.load)
        [System.IO.File]::WriteAllText(
            (Join-Path $PSScriptRoot "tests/integration/tf_output.json"),
            $jsonOut,
            [System.Text.UTF8Encoding]::new($false)
        )
        Write-Ok "tf_output.json written"

        # Assign temporary RBAC roles to the current user for integration tests
        Write-Step "Assigning temporary RBAC roles for integration tests"
        $currentUserId = az ad signed-in-user show --query id -o tsv
        $dcrId = terraform output -raw dcr_immutable_id
        $storageId = (az storage account show --name $storageAccount --resource-group $resourceGroup --query id -o tsv)
        $eventGridTopicId = terraform output -raw eventgrid_topic_id

        # Find the DCR resource ID (ARM) from the immutable ID
        $dcrResourceId = (az resource list --resource-group $resourceGroup --resource-type "Microsoft.Insights/dataCollectionRules" --query "[0].id" -o tsv)

        $roleAssignments = @()
        foreach ($assignment in @(
            @{ Role = "Monitoring Metrics Publisher"; Scope = $dcrResourceId },
            @{ Role = "EventGrid Data Sender"; Scope = $eventGridTopicId },
            @{ Role = "Storage Blob Data Reader"; Scope = $storageId },
            @{ Role = "Storage Table Data Contributor"; Scope = $storageId }
        )) {
            # Always attempt to create – handles "already exists" gracefully.
            # Avoids `az role assignment list --role` which crashes on some role names
            # due to an Azure CLI bug (ValueError: No value for given attribute).
            $result = az role assignment create --assignee $currentUserId --role $assignment.Role --scope $assignment.Scope --output none 2>&1
            if ($LASTEXITCODE -eq 0) {
                $roleAssignments += $assignment
                Write-Ok "Assigned: $($assignment.Role)"
            } elseif ($result -match 'RoleAssignmentExists|already exists') {
                Write-Ok "Already has: $($assignment.Role)"
            } else {
                Write-Warn "Failed to assign: $($assignment.Role) (non-fatal)"
            }
        }

        if ($roleAssignments.Count -gt 0) {
            Write-Warn "Waiting 120s for RBAC propagation..."
            Start-Sleep -Seconds 120
        }

        try {
            Write-Step "Python integration tests"
            python -m pytest tests/integration -v
            if ($LASTEXITCODE -ne 0) { Write-Warn "Some Python integration tests failed (non-fatal)" }
            else { Write-Ok "All Python integration tests passed" }
        }
        finally {
            # Clean up temporary role assignments
            if ($roleAssignments.Count -gt 0) {
                Write-Step "Removing temporary RBAC roles"
                foreach ($assignment in $roleAssignments) {
                    az role assignment delete --assignee $currentUserId --role $assignment.Role --scope $assignment.Scope --output none 2>$null
                    Write-Ok "Removed: $($assignment.Role)"
                }
            }
        }
    }
}
finally {
    # -----------------------------------------------------------------------
    # Re-lock private resources
    # -----------------------------------------------------------------------
    if ($reopenedStorage) {
        Write-Step "Disabling public access on storage account"
        az storage account update `
            --name $storageAccount `
            --resource-group $resourceGroup `
            --public-network-access Disabled `
            --output none
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "WARNING: Failed to re-disable storage public access. Run manually:"
            Write-Warn "  az storage account update --name $storageAccount --resource-group $resourceGroup --public-network-access Disabled"
        }
        else { Write-Ok "Storage public access disabled" }
    }
    if ($reopenedEventGrid) {
        Write-Step "Disabling public access on Event Grid topic"
        az eventgrid topic update `
            --name $eventGridTopicName `
            --resource-group $resourceGroup `
            --public-network-access disabled `
            --output none
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "WARNING: Failed to re-disable Event Grid public access. Run manually:"
            Write-Warn "  az eventgrid topic update --name $eventGridTopicName --resource-group $resourceGroup --public-network-access disabled"
        }
        else { Write-Ok "Event Grid public access disabled" }
    }
    if ($reopenedFunctionApp) {
        Write-Step "Disabling public access on Function App"
        az resource update `
            --resource-group $resourceGroup `
            --name $functionAppName `
            --resource-type "Microsoft.Web/sites" `
            --set properties.publicNetworkAccess=Disabled `
            --output none
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "WARNING: Failed to re-disable Function App public access. Run manually:"
            Write-Warn "  az resource update --resource-group $resourceGroup --name $functionAppName --resource-type Microsoft.Web/sites --set properties.publicNetworkAccess=Disabled"
        }
        else { Write-Ok "Function App public access disabled" }
    }
}
