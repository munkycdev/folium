# Sourced by the checks. A branch is judged as it would be after its merge, like GitHub does with a pull request.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
base=
if [ "$BUILDKITE_BRANCH" != main ]; then
  base=$(git rev-parse --verify origin/main)
  git -c user.name=Nobody -c user.email=nobody@example.invalid merge --quiet --no-edit "$base" \
    || { echo "This branch conflicts with main, so nobody can say what it would do after the merge."; exit 1; }
  echo "Judged together with main at $base"
fi
