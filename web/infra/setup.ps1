<#
.SYNOPSIS
    Creates or updates what folium.munkyc.dev runs on in Azure.

.DESCRIPTION
    Sign in first with az login and gh auth login. Every step looks at what is there already, so running it again only
    adds what is missing. It never removes anything.

    It makes a resource group, one small container app in the Container Apps environment that Bibliotaph already uses,
    and an app registration that GitHub Actions deploys with. That registration may change this one app and nothing else.
    There are no secrets.

    With -Albums it also makes the private storage for shared albums, which only ever grows (ADR 030). The site may
    read there and add new files. It has no right to change or remove one, and the script stops if it finds more rights.

.EXAMPLE
    ./web/infra/setup.ps1

.EXAMPLE
    # Once the DNS records it printed are in place:
    ./web/infra/setup.ps1 -BindDomain

.EXAMPLE
    # Lets another Mac publish from now on. The one before has published 12 entries.
    ./web/infra/setup.ps1 -Publisher KEY -Until 12

.EXAMPLE
    # Shuts every guest out of every album, for a Mac that is lost or broken. -OpenGuests takes it back.
    ./web/infra/setup.ps1 -CloseGuests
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
    [switch] $BindDomain,

    # Makes the storage for shared albums.
    [switch] $Albums,

    # The public half of the key of the Mac that may publish, as Folium shows it.
    [string] $Publisher,

    # Only when another Mac takes over: the number of the last entry that the Mac before has published. What it signed until
    # then stays good, and it can publish nothing more. If the number is too low, the albums that it said more about stay shut.
    # Folium on the new Mac can neither show nor close what the one before has shared (ADR 030), so close those albums first.
    # A number that was wrong can be given again with the same key.
    [ValidateRange(0, [long]::MaxValue)]
    [long] $Until,

    [switch] $CloseGuests,
    [switch] $OpenGuests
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

# Changes settings of the site and waits until the version with them is the one that answers.
function Set-SiteSetting([string[]] $settings) {
    # The image of the version that answers now. The one that was asked for last may never have started.
    $ready = (Find containerapp show -n $App -g $ResourceGroup).properties.latestReadyRevisionName
    $image = (Find containerapp revision show -n $App -g $ResourceGroup --revision $ready).properties.template.containers[0].image
    if (-not $image) { throw "Nobody knows which version of $App answers now." }
    az containerapp update -n $App -g $ResourceGroup --image $image --set-env-vars @settings -o none
    for ($attempt = 1; $attempt -le 36; $attempt++) {
        $state = (Find containerapp show -n $App -g $ResourceGroup).properties
        if ($state.latestRevisionName -eq $state.latestReadyRevisionName) { return }
        Start-Sleep -Seconds 5
    }
    throw "$($state.latestRevisionName) did not start, so the settings do not count yet. See: az containerapp logs show -n $App -g $ResourceGroup --revision $($state.latestRevisionName)"
}

# Nothing else is looked at first, because this may be urgent.
if ($CloseGuests -and $OpenGuests) { throw 'Either -CloseGuests or -OpenGuests.' }
if ($CloseGuests -or $OpenGuests) {
    Step $(if ($CloseGuests) { 'Shutting all guests out' } else { 'Letting guests with a good code in again' })
    Set-SiteSetting "Guests__Closed=$($CloseGuests.ToString().ToLowerInvariant())"
    Write-Host '  done. The version before may answer for a few more seconds'
    return
}
if ($Publisher) {
    $key = [Security.Cryptography.ECDsa]::Create()
    $read = 0
    try { $key.ImportSubjectPublicKeyInfo([Convert]::FromBase64String($Publisher), [ref] $read) }
    catch { throw "-Publisher is not the public half of a key: $($_.Exception.Message)" }
    if ($key.ExportParameters($false).Curve.Oid.FriendlyName -notin 'nistP256', 'ECDSA_P256') { throw '-Publisher is a key of another kind than P-256.' }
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
    # CI makes the first image when web/ reaches main. Later ones go live with each merge that changes web/.
    $name = $Image -replace '^ghcr\.io/', ''
    try {
        $token = (Invoke-RestMethod "https://ghcr.io/token?scope=repository:${name}:pull").token
        $found = Invoke-WebRequest -Method Head "https://ghcr.io/v2/$name/manifests/main" -Headers @{
            Authorization = "Bearer $token"
            Accept        = 'application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json'
        }
        # By its checksum, because "main" is another image after each merge, and nobody could go back to this one.
        $first = "$Image@$($found.Headers['Docker-Content-Digest'])"
    }
    catch {
        throw "${Image}:main can't be pulled without signing in ($($_.Exception.Message)). Either the workflow web has not finished on main yet, or the package is private: make it public at https://github.com/users/munkycdev/packages/container/folium-web/settings (Change visibility). Then run this again."
    }
    # One replica that is always on, so that nobody waits for a start.
    az containerapp create -n $App -g $ResourceGroup --environment $environment.id --image $first `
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

if ($Albums) {
    Step 'Storage for shared albums'
    # The name has to be free in all of Azure, so it ends in something that only this subscription has.
    $subscription = az account show --query id -o tsv
    $sum = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($subscription)))
    $storage = 'stfolium' + $sum.Substring(0, 12).ToLowerInvariant()
    $container = 'albums'
    if (-not (Find storage account show -n $storage -g $ResourceGroup)) {
        az storage account create -n $storage -g $ResourceGroup -l $location --kind StorageV2 --sku Standard_LRS --access-tier Hot -o none
    }
    # Said each time, so that a setting which somebody changed by hand comes back.
    az storage account update -n $storage -g $ResourceGroup --https-only true --min-tls-version TLS1_2 `
        --allow-blob-public-access false --allow-shared-key-access false -o none
    # A file that somebody with more rights than the site replaces or removes by mistake can be brought back for a year.
    az storage account blob-service-properties update --account-name $storage -g $ResourceGroup --enable-versioning true `
        --enable-delete-retention true --delete-retention-days 365 --enable-container-delete-retention true --container-delete-retention-days 365 -o none
    if (Find storage account management-policy show --account-name $storage -g $ResourceGroup) {
        throw "$storage has a rule that moves or removes files by itself. Folium never makes one. Look at it in Azure (Lifecycle management) before you go on."
    }
    if (-not (Find storage container-rm show --storage-account $storage -g $ResourceGroup -n $container)) {
        az storage container-rm create --storage-account $storage -g $ResourceGroup -n $container --public-access off -o none
    }
    $account = Find storage account show -n $storage -g $ResourceGroup
    if (-not (@(Find lock list --resource $account.id) | Where-Object level -eq 'CanNotDelete')) {
        az lock create --name 'keep the albums' --lock-type CanNotDelete --resource $account.id --notes 'Folium never deletes photos.' -o none
    }
    Write-Host "  $storage, private, keeps every version, locked against removal"

    $may = @('Microsoft.Storage/storageAccounts/blobServices/containers/blobs/add/action', 'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read')
    $role = 'Folium albums, read and add'
    $groupScope = "/subscriptions/$subscription/resourceGroups/$ResourceGroup"
    if (-not (Find role definition list --name $role --scope $groupScope)) {
        WithJsonFile @{
            Name = $role; Description = 'Read files and add new ones. Not replace, change or remove any.'
            Actions = @(); DataActions = $may; AssignableScopes = @($groupScope)
        } { param($file) az role definition create --role-definition "@$file" -o none }
    }
    $visitor = (Find containerapp identity show -n $App -g $ResourceGroup).principalId
    if (-not $visitor) { $visitor = az containerapp identity assign -n $App -g $ResourceGroup --system-assigned --query principalId -o tsv }
    $place = "$($account.id)/blobServices/default/containers/$container"
    Grant $visitor $role $place

    # What the site may really do, also by a group or a right from further up. It has to be exactly the two rights.
    $rights = @(Find role assignment list --assignee $visitor --all) + @(Find role assignment list --assignee $visitor --scope $place --include-inherited --include-groups)
    $other = @($rights | Where-Object { $_.roleDefinitionName -ne $role -or $_.scope -ne $place })
    if ($other) { throw "The site has more rights than it needs, so the albums are not connected: $($other.ForEach({ "$($_.roleDefinitionName) on $($_.scope)" }) -join '; ')" }
    $allowed = @((Find role definition list --name $role --scope $groupScope).permissions)
    if ($allowed.Count -ne 1 -or $allowed[0].actions -or (Compare-Object @($allowed[0].dataActions) $may)) {
        throw "The role '$role' was changed in Azure and allows something else than reading and adding, so the albums are not connected."
    }
    Write-Host '  the site can read there and add, and nothing else'
    Set-SiteSetting "Store__Container=$($account.primaryEndpoints.blob)$container"
}

if ($Publisher) {
    Step 'The Mac that may publish'
    $settings = @{}
    foreach ($one in (Find containerapp show -n $App -g $ResourceGroup).properties.template.containers[0].env) { $settings[$one.name] = $one.value }
    if (-not $settings['Store__Container']) { throw 'There is no storage for albums yet. Run this with -Albums first.' }
    $macs = @(for ($i = 0; $settings["Publisher__Keys__${i}__Key"]; $i++) { $settings["Publisher__Keys__${i}__Key"] })
    if ($Publisher -in ($macs | Select-Object -SkipLast 1)) { throw 'This Mac has handed over to another one. It needs a new key to publish again.' }
    if (-not $macs) { Set-SiteSetting "Publisher__Keys__0__Key=$Publisher" }
    elseif ($macs[-1] -ne $Publisher) {
        if (-not $PSBoundParameters.ContainsKey('Until')) { throw 'Another Mac may publish. To let this one take over, say with -Until which entry was its last.' }
        # In one step, so that there is no moment with two Macs or none.
        Set-SiteSetting "Publisher__Keys__$($macs.Count - 1)__Until=$Until", "Publisher__Keys__$($macs.Count)__Key=$Publisher"
    }
    elseif ($macs.Count -gt 1 -and $PSBoundParameters.ContainsKey('Until') -and $settings["Publisher__Keys__$($macs.Count - 2)__Until"] -ne "$Until") {
        # Such as after a number that was too low.
        Set-SiteSetting "Publisher__Keys__$($macs.Count - 2)__Until=$Until"
    }
    Write-Host '  this Mac may publish, and no other'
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
Write-Host "  each merge into main that changes web/ goes live by itself once its checks pass"
