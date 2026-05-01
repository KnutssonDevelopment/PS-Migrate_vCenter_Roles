param(
    [string]$SourceVCenter,
    [string]$DestinationVCenter,
    [string[]]$Roles,
    [string]$ExportPath = ".\RoleExports"
)

function Invoke-VCenterRoleMigration {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$SourceVCenter,

        [Parameter(Mandatory)]
        [string]$DestinationVCenter,

        [Parameter(Mandatory)]
        [string[]]$Roles,

        [string]$ExportPath = ".\RoleExports"
    )

    $sourceVc = $null
    $destVc = $null
    $disconnectSourceOnExit = $false
    $disconnectDestOnExit = $false

    try {
        if (-not (Test-Path -Path $ExportPath)) {
            New-Item -Path $ExportPath -ItemType Directory -Force | Out-Null
        }

        $sourceVc = Get-VIServer -Server $SourceVCenter -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $sourceVc) {
            $sourceVc = Connect-VIServer -Server $SourceVCenter -ErrorAction Stop
            $disconnectSourceOnExit = $true
            Write-Verbose "Connected to source vCenter '$SourceVCenter'."
        }
        else {
            Write-Verbose "Using existing source vCenter connection '$SourceVCenter'."
        }

        $destVc = Get-VIServer -Server $DestinationVCenter -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $destVc) {
            $destVc = Connect-VIServer -Server $DestinationVCenter -ErrorAction Stop
            $disconnectDestOnExit = $true
            Write-Verbose "Connected to destination vCenter '$DestinationVCenter'."
        }
        else {
            Write-Verbose "Using existing destination vCenter connection '$DestinationVCenter'."
        }

        foreach ($roleName in $Roles) {
            $xmlPath = Join-Path -Path $ExportPath -ChildPath "$roleName.xml"

            try {
                if (Test-Path -Path $xmlPath) {
                    $exportedRole = Import-Clixml -Path $xmlPath -ErrorAction Stop
                    Write-Verbose "Imported role XML for '$roleName'."
                }
                else {
                    $role = Get-VIRole -Name $roleName -Server $sourceVc -ErrorAction Stop
                    $role | Export-Clixml -Path $xmlPath -ErrorAction Stop
                    $exportedRole = $role
                    Write-Verbose "Exported role '$roleName' from source."
                }
            }
            catch {
                Write-Warning "Skipping '$roleName': failed to export/import role definition. $_"
                continue
            }

            $privIds = @($exportedRole.PrivilegeList)
            $destPrivileges = @(Get-VIPrivilege -Id $privIds -Server $destVc -ErrorAction SilentlyContinue)

            $missingPrivs = $privIds | Where-Object { $_ -notin $destPrivileges.Id }
            if ($missingPrivs.Count -gt 0) {
                Write-Warning "Role '$roleName' has privileges missing on destination: $($missingPrivs -join ', ')"
            }

            try {
                $null = Get-VIRole -Name $roleName -Server $destVc -ErrorAction Stop
                Write-Verbose "Role '$roleName' already exists on destination. Skipping."
                continue
            }
            catch {
                # Role does not exist yet. Continue with creation.
            }

            if ($destPrivileges.Count -eq 0) {
                Write-Warning "Skipping '$roleName': no valid destination privileges found."
                continue
            }

            if ($PSCmdlet.ShouldProcess($DestinationVCenter, "Create role '$roleName'")) {
                New-VIRole -Server $destVc -Name $roleName -Privilege $destPrivileges -ErrorAction Stop | Out-Null
                Write-Verbose "Created role '$roleName' on destination."
            }
        }
    }
    finally {
        if ($disconnectSourceOnExit -and $sourceVc) {
            Disconnect-VIServer -Server $sourceVc -Confirm:$false | Out-Null
            Write-Verbose "Disconnected temporary source connection '$SourceVCenter'."
        }
        if ($disconnectDestOnExit -and $destVc) {
            Disconnect-VIServer -Server $destVc -Confirm:$false | Out-Null
            Write-Verbose "Disconnected temporary destination connection '$DestinationVCenter'."
        }
    }
}

if ($MyInvocation.InvocationName -ne ".") {
    if (-not $SourceVCenter -or -not $DestinationVCenter -or -not $Roles) {
        throw "When running this script directly, provide -SourceVCenter, -DestinationVCenter, and -Roles."
    }

    Invoke-VCenterRoleMigration @PSBoundParameters
}
