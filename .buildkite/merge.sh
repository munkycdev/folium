# Sourced by the checks. A branch is judged as it would be after its merge, like GitHub does with a pull request.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)" # from wherever it is called in the checkout, because this file can lie outside of it (mac/linux.yaml)
if [ "$BUILDKITE_BRANCH" != main ] && [ -z "${BASE:-}" ]; then
  # The full name, because a tag called origin/main would win otherwise.
  BASE=$(git rev-parse --verify "${MAIN_AT:-refs/remotes/origin/main}^{commit}")
  git -c user.name=Nobody -c user.email=nobody@example.invalid merge --quiet --no-edit "$BASE" \
    || { echo "This branch conflicts with main, so nobody can say what it would do after the merge."; exit 1; }
  echo "Judged together with main at $BASE"
  export BASE
  exec bash "$0" "$@" # the merge may have changed the script that runs
fi
