#!/usr/bin/env bash
# What Octopus runs on a machine of its own, from the release. It only hands over what Octopus knows about the environment.
# get_octopusvariable comes from Octopus, which reads this file into a script of its own.
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
of() { get_octopusvariable "Project.$1"; }
APP=$(of App) GROUP=$(of Group) REGISTRY=$(of Registry) KEY=$(of RegistryKey) ADDS_IMAGE=$(of AddsImage) SITE=$(of Site) ALBUM=$(of ProbeAlbum) \
  CLIENT=$(of Azure.Client) TENANT=$(of Azure.TenantId) SUBSCRIPTION=$(of Azure.SubscriptionNumber) TOKEN=$(of Azure.OpenIdConnect.Jwt) \
  VERSION=$(get_octopusvariable Octopus.Release.Number) bash golive.sh 2>&1 # Octopus marks everything else as an error. The end of it says whether it worked
