# What setup.ps1 and octopus.ps1 share. Both load it, and by itself it changes nothing.

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

function Step([string] $text) { Write-Host "`n== $text" -ForegroundColor Cyan }

# $null for something that is not there yet. Any other failure stops the script, because taking it for "not there"
# would go on to create what exists.
function Find {
    $PSNativeCommandUseErrorActionPreference = $false
    $errors = (New-TemporaryFile).FullName
    try {
        $result = az @args -o json 2>$errors
        $message = Get-Content $errors -Raw
    }
    finally { Remove-Item $errors }
    if ($LASTEXITCODE -ne 0) {
        if ($message -match 'NotFound|not found|does not exist') { return $null }
        throw "az $($args -join ' ') failed: $message"
    }
    if ($result) { $result | ConvertFrom-Json }
}

function WithJsonFile([object] $body, [scriptblock] $action) {
    $file = New-TemporaryFile
    try {
        $body | ConvertTo-Json -Depth 5 | Set-Content $file
        & $action $file.FullName
    }
    finally { Remove-Item $file }
}

# A new app registration takes a while to be known everywhere.
function Grant([string] $principal, [string] $role, [string] $scope) {
    for ($attempt = 1; ; $attempt++) {
        try {
            if (Find role assignment list --assignee $principal --role $role --scope $scope) { return }
            az role assignment create --assignee-object-id $principal --assignee-principal-type ServicePrincipal `
                --role $role --scope $scope -o none
            Write-Host "  granted $role"
            return
        }
        catch {
            if ($attempt -ge 12) { throw }
            Write-Host "  waiting for Azure to know the registration ($attempt)..."
            Start-Sleep -Seconds 10
        }
    }
}

# A name has to be free in all of Azure, so it ends in something that only this subscription has.
function Get-OwnName([string] $prefix, [string] $also = '') {
    $subscription = az account show --query id -o tsv
    $sum = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes("$subscription$also")))
    "$prefix$($sum.Substring(0, 12).ToLowerInvariant())"
}

# The registration that something outside of Azure signs in as, without a secret. It believes these subjects of one issuer.
function Get-Registration([string] $title, [string] $issuer, [Collections.IDictionary] $subjects) {
    $registration = @(Find ad app list --display-name $title) | Where-Object displayName -eq $title | Select-Object -First 1
    if (-not $registration) { $registration = az ad app create --display-name $title -o json | ConvertFrom-Json }
    $principal = Find ad sp show --id $registration.appId
    if (-not $principal) { $principal = az ad sp create --id $registration.appId -o json | ConvertFrom-Json }
    $trusted = @(Find ad app federated-credential list --id $registration.id)
    foreach ($subject in $subjects.GetEnumerator()) {
        if ($trusted | Where-Object { $_.issuer -eq $issuer -and $_.subject -eq $subject.Value }) { continue }
        $what = ($trusted | Where-Object name -eq $subject.Key) ? @('update', '--federated-credential-id', $subject.Key) : @('create')
        WithJsonFile @{ name = $subject.Key; issuer = $issuer; subject = $subject.Value; audiences = @('api://AzureADTokenExchange') } {
            param($file) az ad app federated-credential @what --id $registration.id --parameters "@$file" -o none
        }
    }
    @{ Client = $registration.appId; Principal = $principal.id }
}

# Lets it change this one app and nothing else.
function Grant-Deploy([string] $principal, [string] $site, [string] $environment) {
    Grant $principal 'Contributor' $site
    # Changing an app also needs the right to join its environment. Bibliotaph's setup made this role, which allows nothing else.
    $join = 'Container Apps environment join'
    if (-not (Find role definition list --name $join)) {
        WithJsonFile @{
            Name = $join; Description = 'Deploy a container app into an existing environment.'
            Actions = @('Microsoft.App/managedEnvironments/join/action', 'Microsoft.App/managedEnvironments/read')
            AssignableScopes = @("/subscriptions/$(az account show --query id -o tsv)")
        } { param($file) az role definition create --role-definition "@$file" -o none }
    }
    Grant $principal $join $environment
}
