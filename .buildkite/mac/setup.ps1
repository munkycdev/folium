<#
.SYNOPSIS
    Lets this Mac run Folium's Linux checks for Buildkite, in a closed Linux machine.

.DESCRIPTION
    Makes a virtual machine with Lima and starts Buildkite's agent in it. The machine sees no folder of the Mac (linux.yaml).
    It asks once for an agent token and hands it to the machine. It is stored nowhere else.
    Make the token at Buildkite under Agents, Default cluster, Agent Tokens, New Token, with access to the queue `mac` only.
    Running this again changes nothing that is right already.

.EXAMPLE
    ./.buildkite/mac/setup.ps1

.EXAMPLE
    # Makes the machine anew. It asks for a token again.
    ./.buildkite/mac/setup.ps1 -Renew

.EXAMPLE
    # Takes the machine away again. Revoke its token at Buildkite afterwards.
    ./.buildkite/mac/setup.ps1 -Remove
#>
#Requires -Version 7.3
[CmdletBinding(PositionalBinding = $false)]
param(
    [switch] $Renew,
    [switch] $Remove
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$machine = 'folium-linux'

function Step([string] $what) { Write-Host "`n$what" -ForegroundColor Cyan }
function Inside { limactl shell --workdir / $machine @args }
function Test-Inside {
    $PSNativeCommandUseErrorActionPreference = $false
    Inside @args *> $null
    $LASTEXITCODE -eq 0
}
function Get-Machine { @(limactl list --json | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object name -eq $machine)[0] }

if (-not $IsMacOS) { throw 'This is for the Mac.' }
if (-not (Get-Command limactl -ErrorAction Ignore)) {
    if ($Remove) { Write-Host 'Lima is not installed, so there is no machine.'; return }
    Step 'Lima'
    brew install lima
}

$found = Get-Machine
if ($found -and ($Renew -or $Remove)) {
    Step 'Taking the machine away'
    try { limactl autostart disable $machine } catch { Write-Host '  it did not start with the Mac' }
    limactl delete --force $machine
    $found = $null
}
if ($Remove) { Write-Host "  done. Revoke its token at Buildkite, if you have not."; return }

Step 'The closed Linux machine'
if (-not $found) { limactl create --tty=false --name=$machine (Join-Path $PSScriptRoot 'linux.yaml') }
# Registered first, because then macOS runs it and not this window, and closing the terminal leaves it alone.
limactl autostart enable $machine
# The service being there is not enough: the running machine has to be the service's own process.
function Test-ByMacOS {
    $PSNativeCommandUseErrorActionPreference = $false
    $service = (launchctl print "gui/$(id -u)/io.lima-vm.autostart.$machine" 2> $null) -join "`n"
    $service -match '(?m)^\s*pid = (\d+)\s*$' -and [int]$Matches[1] -eq (Get-Machine).hostAgentPID
}
if ((Get-Machine).status -eq 'Running' -and -not (Test-ByMacOS)) { limactl stop $machine }
if ((Get-Machine).status -ne 'Running') { limactl start --tty=false $machine }
if (-not (Test-ByMacOS)) {
    limactl stop $machine
    limactl autostart disable $machine
    throw 'macOS did not take over the machine, so it was stopped. It would have ended with this window. Tell Claude.'
}
if (@((Get-Machine).config.mounts | Where-Object { $_ }).Count -or (Test-Inside test -e $HOME)) {
    limactl stop $machine
    limactl autostart disable $machine
    throw "$machine can see a folder of this Mac, so it was stopped. It must not. Tell Claude."
}
# A start that failed half way, for example without a network, is made up for at the next one.
if (-not (Test-Inside sudo test -x /usr/local/sbin/folium-ready)) { limactl stop $machine; limactl start --tty=false $machine }
Inside sudo test -x /usr/local/sbin/folium-ready
Inside sudo nft list table inet folium | Out-Null
Write-Host '  running, and it sees no folder of this Mac'

Step "Buildkite's agent"
$new = -not (Test-Inside sudo test -s /etc/buildkite-agent/token)
if ($new) {
    $token = Read-Host '  Agent token (it is not shown)' -MaskInput
    if (-not $token) { throw 'Without a token the agent cannot sign in.' }
    $token.Trim() | limactl shell --workdir / $machine sudo sh -c 'umask 077; tr -d "\r\n" > /etc/buildkite-agent/token; chown buildkite-agent: /etc/buildkite-agent/token'
}
Inside sudo systemctl restart buildkite-agent
# Only what the agent wrote since this start counts.
$ready = 'journalctl _SYSTEMD_INVOCATION_ID=$(systemctl show --property InvocationID --value buildkite-agent) | grep -q "Waiting for instructions"'
for ($attempt = 1; -not (Test-Inside sudo sh -c $ready); $attempt++) {
    if ($attempt -ge 20) {
        Inside sudo journalctl -u buildkite-agent -n 20 --no-pager -o cat
        if (-not $new) { throw 'The agent did not sign in. It goes on trying, so look at your network first. For another token, run this with -Renew.' }
        Inside sudo sh -c 'systemctl stop buildkite-agent; rm -f /etc/buildkite-agent/token'
        throw 'The agent did not sign in. Was it the right token? Run this again to give another one.'
    }
    Start-Sleep -Seconds 3
}
Write-Host '  signed in, and waiting for work'

Write-Host "`nDone. You can close this window. Checks run while this Mac is awake, and wait while it sleeps." -ForegroundColor Green
Write-Host "The machine starts by itself when you sign in."
