# -----------------------------------------------------------------------------
# Azure Monitor Workbook – SKU Availability Dashboard
# -----------------------------------------------------------------------------
resource "azurerm_application_insights_workbook" "dashboard" {
  name                = random_uuid.workbook.result
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  display_name        = "SKU Availability Dashboard"
  description         = "Real-time and historical view of VM SKU capacity across Azure regions."
  source_id           = lower(azurerm_log_analytics_workspace.this.id)

  data_json = jsonencode({
    version = "Notebook/1.0"
    items = [
      # ── Title ──────────────────────────────────────────────────────────
      {
        type = 1
        content = {
          json = "# SKU Availability Dashboard\nMonitoring capacity-reservation probe results from **SkuAvailability_CL**. Data refreshes automatically."
        }
        name = "title"
      },

      # ── Parameters: time range + SKU filter ────────────────────────────
      {
        type = 9
        content = {
          version                 = "KqlParameterItem/1.0"
          crossComponentResources = [azurerm_log_analytics_workspace.this.id]
          parameters = [
            {
              id         = "time-range"
              version    = "KqlParameterItem/1.0"
              name       = "TimeRange"
              type       = 4
              isRequired = true
              value = {
                durationMs = 86400000
              }
              typeSettings = {
                selectableValues = [
                  { durationMs = 7200000 },
                  { durationMs = 28800000 },
                  { durationMs = 86400000 },
                  { durationMs = 604800000 },
                  { durationMs = 2592000000 },
                ]
              }
              label = "Time Range"
            },
            {
              id                      = "sku-filter"
              version                 = "KqlParameterItem/1.0"
              name                    = "SkuFilter"
              type                    = 2
              isRequired              = false
              multiSelect             = true
              quote                   = "'"
              delimiter               = ","
              query                   = "SkuAvailability_CL | distinct SkuName | order by SkuName asc"
              crossComponentResources = [azurerm_log_analytics_workspace.this.id]
              typeSettings = {
                additionalResourceOptions = ["value::all"]
                showDefault               = false
              }
              defaultValue = "value::all"
              queryType    = 0
              resourceType = "microsoft.operationalinsights/workspaces"
              label        = "SKU Name"
            },
            {
              id                      = "location-filter"
              version                 = "KqlParameterItem/1.0"
              name                    = "LocationFilter"
              type                    = 2
              isRequired              = false
              multiSelect             = true
              quote                   = "'"
              delimiter               = ","
              query                   = "SkuAvailability_CL | distinct Location | order by Location asc"
              crossComponentResources = [azurerm_log_analytics_workspace.this.id]
              typeSettings = {
                additionalResourceOptions = ["value::all"]
                showDefault               = false
              }
              defaultValue = "value::all"
              queryType    = 0
              resourceType = "microsoft.operationalinsights/workspaces"
              label        = "Location"
            }
          ]
          style = "pills"
        }
        name = "parameters"
      },

      # ── Hidden tab parameter (initialises selectedTab so first tab shows on load) ─
      {
        type = 9
        content = {
          version = "KqlParameterItem/1.0"
          parameters = [
            {
              id                 = "tab-default"
              version            = "KqlParameterItem/1.0"
              name               = "selectedTab"
              type               = 1
              isRequired         = false
              value              = "tab-status"
              isHiddenWhenLocked = true
            }
          ]
          style = "above"
        }
        name = "hidden-tab-param"
      },

      # ── Tab group ──────────────────────────────────────────────────────
      {
        type = 11
        content = {
          version = "LinkItem/1.0"
          style   = "tabs"
          links = [
            { id = "tab-status", cellValue = "selectedTab", linkTarget = "parameter", linkLabel = "Current Status", subTarget = "tab-status" },
            { id = "tab-timeline", cellValue = "selectedTab", linkTarget = "parameter", linkLabel = "Availability Trend", subTarget = "tab-timeline" },
            { id = "tab-changes", cellValue = "selectedTab", linkTarget = "parameter", linkLabel = "State Changes", subTarget = "tab-changes" },
            { id = "tab-errors", cellValue = "selectedTab", linkTarget = "parameter", linkLabel = "Error Analysis", subTarget = "tab-errors" },
            { id = "tab-perf", cellValue = "selectedTab", linkTarget = "parameter", linkLabel = "Check Performance", subTarget = "tab-perf" },
          ]
        }
        name = "tabs"
      },

      # ══════════════════════════════════════════════════════════════════
      #  TAB 1 – Current Status
      # ══════════════════════════════════════════════════════════════════
      {
        type = 12
        content = {
          version   = "NotebookGroup/1.0"
          groupType = 0
          items = [
            {
              type = 3
              content = {
                version                 = "KqlItem/1.0"
                query                   = <<-EOQ
                  SkuAvailability_CL
                  | summarize arg_max(TimeGenerated, *) by SkuName, Location, Zone
                  | summarize Total=count(), Avail=countif(Available == true), Unavail=countif(Available == false)
                  | extend rows=pack_array(
                      pack("Label", "Total Checks", "Value", Total, "Status", "info"),
                      pack("Label", "Available", "Value", Avail, "Status", "success"),
                      pack("Label", "Unavailable", "Value", Unavail, "Status", "error"))
                  | mv-expand rows
                  | project Label=tostring(rows.Label), Value=tolong(rows.Value), Status=tostring(rows.Status)
                EOQ
                size                    = 4
                queryType               = 0
                resourceType            = "microsoft.operationalinsights/workspaces"
                crossComponentResources = [azurerm_log_analytics_workspace.this.id]
                visualization           = "tiles"
                tileSettings = {
                  showBorder = true
                  titleContent = {
                    columnMatch = "Label"
                    formatter   = 1
                  }
                  leftContent = {
                    columnMatch = "Value"
                    formatter   = 12
                    formatOptions = {
                      palette = "auto"
                    }
                    numberFormat = {
                      unit    = 17
                      options = { style = "decimal", maximumFractionDigits = 0 }
                    }
                  }
                }
              }
              name = "summary-tiles"
            },
            {
              type = 3
              content = {
                version                 = "KqlItem/1.0"
                query                   = <<-EOQ
                  SkuAvailability_CL
                  | where SkuName in ({SkuFilter}) or '{SkuFilter:label}' == 'All'
                  | where Location in ({LocationFilter}) or '{LocationFilter:label}' == 'All'
                  | summarize arg_max(TimeGenerated, *) by SkuName, Location, Zone
                  | project ['Last Check']=TimeGenerated, SKU=SkuName, Location, Zone,
                            Available, ['Desired Count']=DesiredCount,
                            ['Error Code']=ErrorCode, ['Check Duration (s)']=CheckDurationSec
                  | order by SKU asc, Location asc, Zone asc
                EOQ
                size                    = 0
                showExportToExcel       = true
                queryType               = 0
                resourceType            = "microsoft.operationalinsights/workspaces"
                crossComponentResources = [azurerm_log_analytics_workspace.this.id]
                visualization           = "table"
                gridSettings = {
                  formatters = [
                    {
                      columnMatch = "Available"
                      formatter   = 18
                      formatOptions = {
                        thresholdsOptions = "icons"
                        thresholdsGrid = [
                          { operator = "==", thresholdValue = "true", representation = "success", text = "Available" },
                          { operator = "Default", representation = "3", text = "Unavailable" },
                        ]
                      }
                    }
                  ]
                }
              }
              name = "current-status-grid"
            }
          ]
        }
        conditionalVisibility = {
          parameterName = "selectedTab"
          comparison    = "isEqualTo"
          value         = "tab-status"
        }
        name = "group-status"
      },

      # ══════════════════════════════════════════════════════════════════
      #  TAB 2 – Availability Trend
      # ══════════════════════════════════════════════════════════════════
      {
        type = 12
        content = {
          version   = "NotebookGroup/1.0"
          groupType = 0
          items = [
            {
              type = 3
              content = {
                version                 = "KqlItem/1.0"
                query                   = <<-EOQ
                  SkuAvailability_CL
                  | where TimeGenerated {TimeRange}
                  | where SkuName in ({SkuFilter}) or '{SkuFilter:label}' == 'All'
                  | where Location in ({LocationFilter}) or '{LocationFilter:label}' == 'All'
                  | extend Series = strcat(SkuName, " / ", Location, iff(isnotempty(Zone), strcat(" / z", Zone), ""))
                  | summarize Available = iff(countif(Available == false) > 0, 0, 1)
                    by Series, bin(TimeGenerated, case({TimeRange:seconds} <= 7200, 5m, {TimeRange:seconds} <= 28800, 15m, {TimeRange:seconds} <= 86400, 1h, {TimeRange:seconds} <= 604800, 4h, 1d))
                  | render timechart
                EOQ
                size                    = 0
                title                   = "Availability per SKU/Location"
                queryType               = 0
                resourceType            = "microsoft.operationalinsights/workspaces"
                crossComponentResources = [azurerm_log_analytics_workspace.this.id]
                visualization           = "timechart"
              }
              name = "availability-trend-chart"
            },
            {
              type = 3
              content = {
                version                 = "KqlItem/1.0"
                query                   = <<-EOQ
                  SkuAvailability_CL
                  | where TimeGenerated {TimeRange}
                  | where SkuName in ({SkuFilter}) or '{SkuFilter:label}' == 'All'
                  | where Location in ({LocationFilter}) or '{LocationFilter:label}' == 'All'
                  | summarize AvailabilityPct = round(100.0 * countif(Available == true) / count(), 1),
                              TotalChecks    = count()
                    by SkuName, Location, Zone
                  | order by AvailabilityPct asc
                EOQ
                size                    = 0
                title                   = "Availability Summary"
                queryType               = 0
                resourceType            = "microsoft.operationalinsights/workspaces"
                crossComponentResources = [azurerm_log_analytics_workspace.this.id]
                visualization           = "table"
                gridSettings = {
                  formatters = [
                    {
                      columnMatch = "AvailabilityPct"
                      formatter   = 8
                      formatOptions = {
                        min     = 0
                        max     = 100
                        palette = "redGreen"
                      }
                    }
                  ]
                }
              }
              name = "availability-summary-table"
            }
          ]
        }
        conditionalVisibility = {
          parameterName = "selectedTab"
          comparison    = "isEqualTo"
          value         = "tab-timeline"
        }
        name = "group-timeline"
      },

      # ══════════════════════════════════════════════════════════════════
      #  TAB 3 – State Changes
      # ══════════════════════════════════════════════════════════════════
      {
        type = 12
        content = {
          version   = "NotebookGroup/1.0"
          groupType = 0
          items = [
            {
              type = 3
              content = {
                version                 = "KqlItem/1.0"
                query                   = <<-EOQ
                  SkuAvailability_CL
                  | where TimeGenerated {TimeRange}
                  | where StateChange in ("became_available", "became_unavailable")
                  | where SkuName in ({SkuFilter}) or '{SkuFilter:label}' == 'All'
                  | where Location in ({LocationFilter}) or '{LocationFilter:label}' == 'All'
                  | project TimeGenerated, SKU=SkuName, Location, Zone,
                            ['State Change']=StateChange, Available,
                            ['Error Code']=ErrorCode, ['Error Message']=ErrorMessage
                  | order by TimeGenerated desc
                EOQ
                size                    = 0
                title                   = "State Transitions"
                showExportToExcel       = true
                queryType               = 0
                resourceType            = "microsoft.operationalinsights/workspaces"
                crossComponentResources = [azurerm_log_analytics_workspace.this.id]
                visualization           = "table"
                gridSettings = {
                  formatters = [
                    {
                      columnMatch = "State Change"
                      formatter   = 18
                      formatOptions = {
                        thresholdsOptions = "icons"
                        thresholdsGrid = [
                          { operator = "==", thresholdValue = "became_available", representation = "success", text = "{0}{1}" },
                          { operator = "==", thresholdValue = "became_unavailable", representation = "3", text = "{0}{1}" },
                          { operator = "Default", representation = "Blank", text = "{0}{1}" },
                        ]
                      }
                    }
                  ]
                }
              }
              name = "state-changes-grid"
            }
          ]
        }
        conditionalVisibility = {
          parameterName = "selectedTab"
          comparison    = "isEqualTo"
          value         = "tab-changes"
        }
        name = "group-changes"
      },

      # ══════════════════════════════════════════════════════════════════
      #  TAB 4 – Error Analysis
      # ══════════════════════════════════════════════════════════════════
      {
        type = 12
        content = {
          version   = "NotebookGroup/1.0"
          groupType = 0
          items = [
            {
              type = 3
              content = {
                version                 = "KqlItem/1.0"
                query                   = <<-EOQ
                  SkuAvailability_CL
                  | where TimeGenerated {TimeRange}
                  | where Available == false and isnotempty(ErrorCode)
                  | where SkuName in ({SkuFilter}) or '{SkuFilter:label}' == 'All'
                  | where Location in ({LocationFilter}) or '{LocationFilter:label}' == 'All'
                  | summarize Count=count() by ErrorCode, SkuName, Location
                  | order by Count desc
                EOQ
                size                    = 0
                title                   = "Error Code Frequency"
                queryType               = 0
                resourceType            = "microsoft.operationalinsights/workspaces"
                crossComponentResources = [azurerm_log_analytics_workspace.this.id]
                visualization           = "table"
              }
              name = "error-frequency"
            },
            {
              type = 3
              content = {
                version                 = "KqlItem/1.0"
                query                   = <<-EOQ
                  SkuAvailability_CL
                  | where TimeGenerated {TimeRange}
                  | where Available == false and isnotempty(ErrorCode)
                  | summarize Count=count() by ErrorCode
                  | order by Count desc
                EOQ
                size                    = 0
                title                   = "Errors by Code"
                queryType               = 0
                resourceType            = "microsoft.operationalinsights/workspaces"
                crossComponentResources = [azurerm_log_analytics_workspace.this.id]
                visualization           = "piechart"
              }
              name = "error-pie-chart"
            }
          ]
        }
        conditionalVisibility = {
          parameterName = "selectedTab"
          comparison    = "isEqualTo"
          value         = "tab-errors"
        }
        name = "group-errors"
      },

      # ══════════════════════════════════════════════════════════════════
      #  TAB 5 – Check Performance
      # ══════════════════════════════════════════════════════════════════
      {
        type = 12
        content = {
          version   = "NotebookGroup/1.0"
          groupType = 0
          items = [
            {
              type = 3
              content = {
                version                 = "KqlItem/1.0"
                query                   = <<-EOQ
                  SkuAvailability_CL
                  | where TimeGenerated {TimeRange}
                  | where SkuName in ({SkuFilter}) or '{SkuFilter:label}' == 'All'
                  | where Location in ({LocationFilter}) or '{LocationFilter:label}' == 'All'
                  | summarize Avg=round(avg(CheckDurationSec),1),
                              P50=round(percentile(CheckDurationSec,50),1),
                              P95=round(percentile(CheckDurationSec,95),1),
                              Max=round(max(CheckDurationSec),1),
                              Checks=count()
                    by SkuName, Location, Zone
                  | order by P95 desc
                EOQ
                size                    = 0
                title                   = "Probe Duration Statistics (seconds)"
                queryType               = 0
                resourceType            = "microsoft.operationalinsights/workspaces"
                crossComponentResources = [azurerm_log_analytics_workspace.this.id]
                visualization           = "table"
              }
              name = "perf-stats"
            },
            {
              type = 3
              content = {
                version                 = "KqlItem/1.0"
                query                   = <<-EOQ
                  SkuAvailability_CL
                  | where TimeGenerated {TimeRange}
                  | where SkuName in ({SkuFilter}) or '{SkuFilter:label}' == 'All'
                  | where Location in ({LocationFilter}) or '{LocationFilter:label}' == 'All'
                  | extend Series = strcat(SkuName, " / ", Location)
                  | summarize AvgDuration=round(avg(CheckDurationSec),1)
                    by bin(TimeGenerated, 1h), Series
                  | render timechart
                EOQ
                size                    = 0
                title                   = "Average Probe Duration Over Time"
                queryType               = 0
                resourceType            = "microsoft.operationalinsights/workspaces"
                crossComponentResources = [azurerm_log_analytics_workspace.this.id]
                visualization           = "timechart"
              }
              name = "perf-trend"
            }
          ]
        }
        conditionalVisibility = {
          parameterName = "selectedTab"
          comparison    = "isEqualTo"
          value         = "tab-perf"
        }
        name = "group-perf"
      }
    ]
    isLocked            = false
    fallbackResourceIds = [azurerm_log_analytics_workspace.this.id]
    fromTemplateId      = "sentinel-UserWorkbook"
  })

  tags = var.tags
}
