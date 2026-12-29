<#
.SYNOPSIS
    Creates or updates what folium.munkyc.dev runs on in Azure.

.DESCRIPTION
    Sign in first with az login and gh auth login. Every step looks at what is there already, so running it again only
    adds what is missing. It never removes anything.

    It makes a resource group, one small container app in the Container Apps environment that Bibliotaph already uses,
    and an app registration that GitHub Actions deploys with. That registration may change this one app and nothing else.
    There are no secrets.

.EXAMPLE
    ./web/infra/setup.ps1

.EXAMPLE
    # Once the DNS records it printed are in place:
    ./web/infra/setup.ps1 -BindDomain
#>
#Requires -Version 7.3
[CmdletBinding(PositionalBinding = $false)]
param(
    [string] $ResourceGroup = 'rg-folium',
    [string] $App = 'ca-folium-web',
    [string] $Domain = 'folium.munkyc.dev',
    [string] $GitHubRepository = 'munkycdev/folium',
    [string] $Image = 'ghcr.io/munkycdev/folium-web',

    # The app whose Container Apps environment this one joins.
    [string] $NeighbourApp = 'bibliotaph-app',
    [string] $NeighbourResourceGroup = 'rg-bibliotaph',

    # Adds the domain and its free certificate. Needs the DNS records first.
    [switch] $BindDomain
)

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

Step 'Container Apps environment'
$neighbour = Find containerapp show -n $NeighbourApp -g $NeighbourResourceGroup
if (-not $neighbour) { throw "$NeighbourApp is not in $NeighbourResourceGroup. Name another app with -NeighbourApp and -NeighbourResourceGroup." }
$environment = Find containerapp env show --ids $neighbour.properties.environmentId
$location = ($environment.location -replace ' ', '').ToLowerInvariant()
Write-Host "  $($environment.name) in $location"

Step 'Resource group'
if (-not (Find group show -n $ResourceGroup)) { az group create -n $ResourceGroup -l $location -o none }
Write-Host "  $ResourceGroup"

Step 'Container app'
$site = Find containerapp show -n $App -g $ResourceGroup
if (-not $site) {
    # CI makes the first image when web/ reaches main. Later ones go live when the workflow is started by hand.
    $name = $Image -replace '^ghcr\.io/', ''
    try {
        $token = (Invoke-RestMethod "https://ghcr.io/token?scope=repository:${name}:pull").token
        Invoke-WebRequest -Method Head "https://ghcr.io/v2/$name/manifests/main" -Headers @{
            Authorization = "Bearer $token"
            Accept        = 'application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json'
        } | Out-Null
    }
    catch {
        throw "${Image}:main can't be pulled without signing in ($($_.Exception.Message)). Either the workflow web has not finished on main yet, or the package is private: make it public at https://github.com/users/munkycdev/packages/container/folium-web/settings (Change visibility). Then run this again."
    }
    # One replica that is always on, so that nobody waits for a start, and never two: the key of the guests'
    # sessions is in its memory (ADR 029).
    az containerapp create -n $App -g $ResourceGroup --environment $environment.id --image "${Image}:main" `
        --ingress external --target-port 8080 --min-replicas 1 --max-replicas 1 --cpu 0.25 --memory 0.5Gi -o none
    $site = Find containerapp show -n $App -g $ResourceGroup
}
$address = $site.properties.configuration.ingress.fqdn
Write-Host "  running at https://$address"

Step 'Domain'
$binding = @(Find containerapp hostname list -n $App -g $ResourceGroup) | Where-Object name -eq $Domain
if ($binding.bindingType -eq 'SniEnabled') { Write-Host "  https://$Domain has its certificate" }
elseif ($BindDomain) {
    if (-not $binding) { az containerapp hostname add -n $App -g $ResourceGroup --hostname $Domain -o none }
    az containerapp hostname bind -n $App -g $ResourceGroup --hostname $Domain --environment $environment.id --validation-method CNAME -o none
    Write-Host "  https://$Domain is live"
}
else {
    $under = $Domain.Split('.')[0]
    Write-Host "  Add these in Namecheap (munkyc.dev, Advanced DNS), then run this again with -BindDomain:"
    Write-Host "    CNAME record   host $under         value $address"
    Write-Host "    TXT record     host asuid.$under   value $($environment.properties.customDomainConfiguration.customDomainVerificationId)"
}

Step 'What GitHub Actions deploys with'
$title = 'Folium web deploy'
$registration = @(Find ad app list --display-name $title) | Where-Object displayName -eq $title | Select-Object -First 1
if (-not $registration) { $registration = az ad app create --display-name $title -o json | ConvertFrom-Json }
$principal = Find ad sp show --id $registration.appId
if (-not $principal) { $principal = az ad sp create --id $registration.appId -o json | ConvertFrom-Json }

# GitHub names the repository in its tokens with or without the ids of the owner and the repository. Only main is trusted.
$repository = gh api "repos/$GitHubRepository" | ConvertFrom-Json
$owner, $short = $GitHubRepository.Split('/')
$trusted = @(Find ad app federated-credential list --id $registration.id).subject
$subjects = [ordered]@{
    'main'     = "repo:${GitHubRepository}:ref:refs/heads/main"
    'main-ids' = "repo:$owner@$($repository.owner.id)/$short@$($repository.id):ref:refs/heads/main"
}
foreach ($subject in $subjects.GetEnumerator()) {
    if ($trusted -contains $subject.Value) { continue }
    WithJsonFile @{ name = $subject.Key; issuer = 'https://token.actions.githubusercontent.com'; subject = $subject.Value; audiences = @('api://AzureADTokenExchange') } {
        param($file) az ad app federated-credential create --id $registration.id --parameters "@$file" -o none
    }
}
Grant $principal.id 'Contributor' $site.id
# Changing an app also needs the right to join its environment. Bibliotaph's setup made this role, which allows nothing else.
$join = 'Container Apps environment join'
if (-not (Find role definition list --name $join)) {
    WithJsonFile @{
        Name = $join; Description = 'Deploy a container app into an existing environment.'
        Actions = @('Microsoft.App/managedEnvironments/join/action', 'Microsoft.App/managedEnvironments/read')
        AssignableScopes = @("/subscriptions/$(az account show --query id -o tsv)")
    } { param($file) az role definition create --role-definition "@$file" -o none }
}
Grant $principal.id $join $environment.id

$account = Find account show
$settings = [ordered]@{
    AZURE_CLIENT_ID = $registration.appId; AZURE_TENANT_ID = $account.tenantId; AZURE_SUBSCRIPTION_ID = $account.id
    AZURE_RESOURCE_GROUP = $ResourceGroup; AZURE_CONTAINER_APP = $App
}
foreach ($setting in $settings.GetEnumerator()) { gh variable set $setting.Key --body $setting.Value -R $GitHubRepository }
Write-Host "  start the workflow web on main to put a new version live"
