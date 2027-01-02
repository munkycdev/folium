<#
.SYNOPSIS
    Makes what Octopus Deploy needs to put each version on folium.munkyc.dev.

.DESCRIPTION
    Sign in first with az login, and run setup.ps1 -Albums before this if the site is not there yet. Every step looks at what is
    there already, so running it again only adds what is missing. It removes nothing, and the site keeps its version until the
    next release.

    It asks for a key of your Octopus account, made under your name > Profile > My API Keys. It is used while this runs and
    kept nowhere, so let it end after a day.

    Afterwards Buildkite signs in to Octopus with a token of the running job, and only a build of main can. Octopus signs in
    to Azure the same way, and may change this one site, nothing else.

    The one stored secret is a token of GitHub, with which Octopus adds images to GitHub's registry. It asks for it once, and
    Octopus keeps it and shows it to nobody. Make a classic token with the scope write:packages and no other:
    https://github.com/settings/tokens/new?scopes=write:packages&description=Folium%20images%20from%20Octopus

.EXAMPLE
    ./web/infra/octopus.ps1 -Server https://NAME.octopus.app

.EXAMPLE
    # Asks for a new token of GitHub, because the old one has ended.
    ./web/infra/octopus.ps1 -Server https://NAME.octopus.app -NewImageKey
#>
#Requires -Version 7.3
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)] [uri] $Server,
    [string] $ResourceGroup = 'rg-folium',
    [string] $App = 'ca-folium-web',
    [string] $Address = 'https://folium.munkyc.dev',
    # A photo of its test album, a code that opens it, and one that was taken back. Not secret: the photos are in the public domain.
    # Without them nobody could notice a site that shows albums to everybody.
    [string] $Album = 'ijtvmcqmsfrbsj36m92sv87peaf5882x/rezbp3wcq8my5we69gj56nmkgafvkx35 OLYMPIC-W3QB-WPW3-QRJN OLYMPIC-BDDY-SKDV-77VM',

    # Holds the images of all versions, which anybody may fetch. It costs nothing.
    [string] $Images = 'ghcr.io/munkycdev',
    [switch] $NewImageKey,

    # Whose jobs on main may make a release.
    [string] $Pipeline = 'organization:munkyc:pipeline:folium'
)

. "$PSScriptRoot/azure.ps1"
$url = $Server.GetLeftPart([UriPartial]::Authority)
if ($Server.Scheme -ne 'https' -and -not $Server.IsLoopback) { throw 'The address of Octopus has to begin with https://' }
$key = $env:OCTOPUS_API_KEY ? (ConvertTo-SecureString $env:OCTOPUS_API_KEY -AsPlainText) : (Read-Host 'Key of your Octopus account' -AsSecureString)

function Octopus([string] $method, [string] $path, [object] $body) {
    $more = $null -eq $body ? @{} : @{ Body = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $body -Depth 12)); ContentType = 'application/json' }
    Invoke-RestMethod -Method $method "$url/api/$path" -Headers @{ 'X-Octopus-ApiKey' = ConvertFrom-SecureString $key -AsPlainText } @more
}
# The one with this name, or a new one. With -Renew the one that is there gets what this script says now.
function Need([string] $kind, [string] $name, [Collections.IDictionary] $more = @{}, [string] $by = 'Name', [switch] $Renew) {
    $there = @(Octopus GET "$kind/all") | ForEach-Object { $_ } | Where-Object $by -eq $name | Select-Object -First 1
    if ($there -and $Renew) {
        foreach ($one in $more.GetEnumerator()) { $there | Add-Member -Force -NotePropertyName $one.Key -NotePropertyValue $one.Value }
        return Octopus PUT "$kind/$($there.Id)" $there
    }
    if ($there) { return $there }
    Write-Host "  new: $name"
    if ($kind.StartsWith("$in/")) { $more.SpaceId = $in }
    Octopus POST $kind (@{ $by = $name } + $more)
}

# The token, if it can add images and do nothing else with the account.
function Read-ImageKey {
    $given = (Read-Host "  Token of GitHub with write:packages (it is not shown)" -MaskInput).Trim()
    $scopes = (Invoke-WebRequest 'https://api.github.com/' -Headers @{ Authorization = "Bearer $given" }).Headers['X-OAuth-Scopes'] -split ',\s*' | Where-Object { $_ }
    if ('write:packages' -notin $scopes -or @($scopes | Where-Object { $_ -notin 'write:packages', 'read:packages' })) {
        throw "This token may do: $($scopes -join ', '). It has to be a classic one with write:packages and nothing else. Delete it at GitHub and make another."
    }
    $given
}

Step 'Octopus'
$in = 'Spaces-1' # the first one of every Octopus, which .buildkite/release.sh expects too
$found = Octopus GET "spaces/$in"
$issuer = (Invoke-RestMethod "$url/.well-known/openid-configuration").issuer
Write-Host "  $url, space $($found.Name)"
$before = @(Octopus GET "$in/projects/all") | ForEach-Object { $_ } | Where-Object Name -eq 'Folium site'
$had = $before ? @((Octopus GET "$in/projects/$($before.Id)/variables").Variables) : @()
# Before anything changes, because a wrong token ends this. One that Octopus keeps for another environment doesn't count.
$known = @(Octopus GET "$in/environments/all") | ForEach-Object { $_ } | Where-Object Name -eq 'Live'
$imageKey = $NewImageKey -or -not ($had | Where-Object { $_.Name -eq 'Project.RegistryKey' -and @($_.Scope.Environment) -contains $known.Id }) ? (Read-ImageKey) : $null

Step 'The site'
$site = Find containerapp show -n $App -g $ResourceGroup
if (-not $site.identity.principalId) { throw "$App is not there, or has no storage for albums yet. See setup.ps1." }
Write-Host "  $App, asked at $Address"

Step 'What Octopus deploys'
$live = Need "$in/environments" 'Live' @{ Description = 'folium.munkyc.dev. Each version comes here by itself.' }
$lifecycle = Need -Renew "$in/lifecycles" 'Folium site' @{
    Description = 'The live site at once. A version that gives a wrong answer there goes back by itself.'
    Phases      = @(@{ Name = 'Live'; AutomaticDeploymentTargets = @($live.Id); OptionalDeploymentTargets = @(); MinimumEnvironmentsBeforePromotion = 0; IsOptionalPhase = $false })
}
$group = Need "$in/projectgroups" 'Folium'
$project = Need "$in/projects" 'Folium site' @{
    Description = 'Puts folium.munkyc.dev live. Releases come from Buildkite, and carry the image and the scripts that were tested.'
    ProjectGroupId = $group.Id; LifecycleId = $lifecycle.Id; TenantedDeploymentMode = 'Untenanted'
}

$subscription = Find account show
# Only a deployment of this project to this environment. The names are those that Octopus puts into its token.
$who = Get-Registration 'Folium live deploy' $issuer @{
    octopus = "space:$($found.Slug):project:$($project.Slug):environment:$($live.Slug):type:deployment"
}
Grant-Deploy $who.Principal $site.id $site.properties.environmentId | Out-Null
$account = Need -Renew "$in/accounts" 'Azure, live site' @{
    AccountType = 'AzureOidc'; Description = 'No secret. May change the live site.'
    SubscriptionNumber = $subscription.id; TenantId = $subscription.tenantId; ClientId = $who.Client; Audience = 'api://AzureADTokenExchange'
    DeploymentSubjectKeys = @('space', 'project', 'environment', 'type'); HealthCheckSubjectKeys = @('space', 'account', 'type'); AccountTestSubjectKeys = @('space', 'account', 'type')
    EnvironmentIds = @($live.Id); TenantedDeploymentParticipation = 'Untenanted'; TenantIds = @(); TenantTags = @()
}
$values = [ordered]@{
    'Project.Azure'      = 'What signs in to Azure', $account.Id, 'AzureAccount'
    'Project.App'        = 'The container app', $App, 'String'
    'Project.Group'      = 'Its resource group', $ResourceGroup, 'String'
    'Project.Registry'   = 'Where the images are', $Images, 'String'
    'Project.Site'       = 'The address that is asked afterwards', $Address, 'String'
    'Project.ProbeAlbum' = 'A photo, a code that opens it and one that was taken back. Not secret', $Album, 'String'
}
$wanted = @(foreach ($one in $values.GetEnumerator()) {
        @{ Name = $one.Key; Description = $one.Value[0]; Value = $one.Value[1]; Type = $one.Value[2]; IsSensitive = $false; IsEditable = $true; Scope = @{ Environment = @($live.Id) } }
    })
$variables = Octopus GET "$in/projects/$($project.Id)/variables"
$others = @($variables.Variables | Where-Object { $there = $_; -not ($wanted | Where-Object { $_.Name -eq $there.Name -and @($there.Scope.Environment) -contains $_.Scope.Environment[0] }) })
# Octopus never gives the key back, and keeps the one it has if it is sent without a value.
if ($imageKey) {
    $others = @($others | Where-Object Name -ne 'Project.RegistryKey')
    $wanted += @{
        Name = 'Project.RegistryKey'; Description = "GitHub's token that adds images, and nothing else"; Value = $imageKey; Type = 'Sensitive'; IsSensitive = $true; IsEditable = $true
        Scope = @{ Environment = @($live.Id) }
    }
}
$variables.Variables = $others + $wanted
Octopus PUT "$in/projects/$($project.Id)/variables" $variables | Out-Null
if ($imageKey -and ($had | Where-Object { $_.Name -eq 'Project.Registry' -and $_.Value -eq $Images })) {
    # A release keeps the values of the moment it was made, so one that failed with the old token gets the new one too.
    # Not one from before this registry, because its own scripts could not sign in there.
    $newest = @((Octopus GET "$in/projects/$($project.Id)/releases?take=1").Items)[0]
    if ($newest) { Octopus POST "$in/releases/$($newest.Id)/snapshot-variables" @{} | Out-Null }
}

$pool = @(Octopus GET "$in/workerpools/all") | ForEach-Object { $_ } | Where-Object Name -eq 'Hosted Ubuntu'
if (-not $pool) { throw 'This Octopus has no pool Hosted Ubuntu.' }
$process = Octopus GET "$in/projects/$($project.Id)/deploymentprocesses"
$name = 'Put it live, ask it, and go back if an answer is wrong'
$old = @($process.Steps) | Where-Object { $_ }
if ($old | Where-Object Name -ne $name) { throw 'The project has other steps too. Look at them in Octopus before you go on.' }
$process.Steps = @(@{
        Id = $old.Id; Name = $name; Condition = 'Success'; StartTrigger = 'StartAfterPrevious'; PackageRequirement = 'LetOctopusDecide'; Properties = @{}
        Actions = @(@{
                Id = $old.Actions.Id; Name = $name; ActionType = 'Octopus.Script'; WorkerPoolId = $pool.Id; IsDisabled = $false; IsRequired = $true
                Notes = 'Runs octopus.sh of the release, so each version is put live by the script that was tested with it.'
                Environments = @(); ExcludedEnvironments = @(); Channels = @(); TenantTags = @()
                Properties = @{
                    'Octopus.Action.RunOnServer' = 'true'
                    'Octopus.Action.Script.ScriptSource' = 'Package'; 'Octopus.Action.Script.ScriptFileName' = 'octopus.sh'
                    'Octopus.Action.Package.FeedId' = 'feeds-builtin'; 'Octopus.Action.Package.PackageId' = 'folium-site'; 'Octopus.Action.Package.DownloadOnTentacle' = 'False'
                }
                Packages = @(@{ Name = ''; PackageId = 'folium-site'; FeedId = 'feeds-builtin'; AcquisitionLocation = 'Server'; Properties = @{ SelectionMode = 'immediate' } })
            })
    })
Octopus PUT "$in/projects/$($project.Id)/deploymentprocesses" $process | Out-Null
Write-Host "  $url/app#/$in/projects/$($project.Slug)"

Step 'What Buildkite signs in as'
$user = Need 'users' 'folium-buildkite' @{ DisplayName = 'Buildkite, for Folium'; IsService = $true; IsActive = $true } 'Username'
$known = Octopus GET "serviceaccounts/$($user.Id)/oidcidentities/v1?skip=0&take=100"
# Only the step "release" of a build of main.
$subject = "${Pipeline}:ref:refs/heads/main:commit:*:step:release"
# A build can also be started by hand or by another pipeline, with main as its name and any commit. Those don't count.
$identity = @{
    ServiceAccountId = $user.Id; Name = 'The step release on main'; Issuer = 'https://agent.buildkite.com'; Subject = $subject
    ClaimConditions  = @(@{ Claim = 'build_source'; Values = @('webhook') })
}
$there = @($known.OidcIdentities) | Where-Object Name -eq $identity.Name
if ($there) { Octopus PUT "serviceaccounts/$($user.Id)/oidcidentities/$($there.Id)/v1" ($identity + @{ Id = $there.Id }) | Out-Null }
else { Octopus POST "serviceaccounts/$($user.Id)/oidcidentities/create/v1" $identity | Out-Null }
# The roles that Octopus brings along could also edit runbooks or replace a package, so these are its own.
$roles = @(
    @{ Role = Need -Renew 'userroles' 'Folium, add a package' @{ Description = 'Add a new package, never replace one.'; GrantedSystemPermissions = @(); GrantedSpacePermissions = @('FeedView', 'BuiltInFeedPush', 'EnvironmentView', 'LifecycleView') }; Projects = @() }
    @{ Role = Need -Renew 'userroles' 'Folium, make a release' @{ Description = 'Make a release and see how it goes.'; GrantedSystemPermissions = @(); GrantedSpacePermissions = @('ProjectView', 'ProcessView', 'ReleaseView', 'ReleaseCreate', 'DeploymentView', 'TaskView') }; Projects = @($project.Id) }
)
$team = Need "$in/teams" 'Folium releases' @{ Description = 'Buildkite only'; MemberUserIds = @($user.Id); ExternalSecurityGroups = @() }
if (@($team.MemberUserIds) -notcontains $user.Id) { throw "The team $($team.Name) is there already, without $($user.Username). Look at it in Octopus." }
$given = @((Octopus GET "$in/teams/$($team.Id)/scopeduserroles?take=100").Items)
foreach ($one in $roles) {
    if ($given.UserRoleId -contains $one.Role.Id) { continue }
    Octopus POST "$in/scopeduserroles" @{ TeamId = $team.Id; UserRoleId = $one.Role.Id; SpaceId = $in; ProjectIds = $one.Projects; ProjectGroupIds = @(); EnvironmentIds = @(); TenantIds = @() } | Out-Null
}

Write-Host "`nDone. Tell Claude these two lines, which are not secret:" -ForegroundColor Green
Write-Host "  OCTOPUS_URL=$url"
Write-Host "  OCTOPUS_ACCOUNT=$($known.ExternalId)"
