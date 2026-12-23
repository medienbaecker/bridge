#!/bin/sh
set -e
cd "$(dirname "$0")"
version="$(plutil -extract version raw -o - .claude-plugin/plugin.json)"
tag="v$version"
site="$HOME/Work/Projects/apps"
url="https://apps.medienbaecker.com/bridge"
out="$site/public/bridge"

[ -z "$(git status --porcelain)" ] || { echo "the tree is not clean" >&2; exit 1; }
git fetch -q --tags origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "HEAD is not origin/main: commit and push first" >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null || [ -n "$(git ls-remote --tags origin "refs/tags/$tag")" ]; then
  echo "$tag exists: bump the version in .claude-plugin/plugin.json, commit and push" >&2; exit 1
fi

# The plugin's hooks and install/hooks.json must stay the same list.
normalize='.hooks |= (with_entries(.value |= (map(.hooks |= map(select(.command | contains("plugin-ensure") | not) | .command |= sub(".*/bin/bridge"; "bridge"))) | map(select(.hooks | length > 0)))) | with_entries(select(.value | length > 0)))'
[ "$(jq -S "$normalize" hooks/hooks.json)" = "$(jq -S . install/hooks.json)" ] || { echo "hooks/hooks.json and install/hooks.json differ" >&2; exit 1; }

zip=build.noindex/bridge.zip
./scripts/package.sh "$zip"
previous="$(git describe --tags --abbrev=0 2>/dev/null || true)"
if [ -n "$previous" ]; then notes="$(git log --no-merges --format='- %s' "$previous..HEAD" | sed '/^- Bump the plugin to /d')"; else notes="First release"; fi

git -C "$site" pull -q
mkdir -p "$out/releases"
cp "$zip" "$out/releases/Bridge-$version.zip"
cp "$zip" "$out/Bridge.zip"
{ echo "<ul>"; printf '%s\n' "$notes" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/^- \(.*\)/<li>\1<\/li>/'; echo "</ul>"; } > "$out/releases/Bridge-$version.html"
.build/artifacts/sparkle/Sparkle/bin/generate_appcast --account pochi --download-url-prefix "$url/releases/" --maximum-deltas 0 --embed-release-notes -o "$out/appcast.xml" "$out/releases"
git -C "$site" add public/bridge
git -C "$site" commit -qm "Bridge $version" -- public/bridge

gh release create "$tag" "$zip" --target "$(git rev-parse HEAD)" --title "$tag" --notes "$notes"
git fetch -q --tags origin
git -C "$site" push -q
echo "published $tag: $url/Bridge.zip"
