#!/bin/sh
# Installs one flavour: --beta (default) or --stable. Nothing another flavour
# owns is touched.
set -e
cd "$(dirname "$0")"
FLAVOR=beta
for arg in "$@"; do case "$arg" in --stable) FLAVOR=stable;; --beta) FLAVOR=beta;; --dev) FLAVOR=dev;; esac; done
case "$FLAVOR" in
  stable) NAME="Bridge";      CLI=bridge;;
  beta)   NAME="Bridge Beta"; CLI=bridge-beta;;
  # An installed CLI or skill without its app would win an agent's match and
  # then fail; the harness runs dev from build.noindex/.
  dev)    echo "the dev flavour is not installed: scripts/bundle.sh builds it into build.noindex/ for the harness" >&2; exit 1;;
esac

echo "building $NAME"
./build.sh "--$FLAVOR" --release >/dev/null

echo "installing the app and the CLI"
mkdir -p "$HOME/Applications" "$HOME/.local/bin"
# Never write over a running Mach-O in place: the process is killed on its next
# exec. Copy, then rename.
APP="$HOME/Applications/$NAME.app"
rm -rf "$APP.new" "$APP.old"
cp -R "build.noindex/$NAME.app" "$APP.new"
[ -d "$APP" ] && mv "$APP" "$APP.old"
mv "$APP.new" "$APP"
rm -rf "$APP.old"
codesign --verify --deep "$APP" || { echo "install failed: $APP does not verify" >&2; exit 1; }
BIN="$APP/Contents/Helpers/$CLI"
"$BIN" --help >/dev/null 2>&1 || { echo "install failed: $BIN does not run (exit $?)" >&2; exit 1; }
ln -sfn "$BIN" "$HOME/.local/bin/$CLI"

# Only stable installs the skill: a beta skill would compete with it for
# every agent that says "bridge".
if [ "$FLAVOR" != beta ]; then
  echo "installing the skill"
  ./scripts/install-skill.sh "$HOME/.claude/skills/$CLI"
  echo "done: ~/Applications/$NAME.app, ~/.local/bin/$CLI, ~/.claude/skills/$CLI"
else
  echo "done: ~/Applications/$NAME.app, ~/.local/bin/$CLI (no skill for beta; the skill is bridge)"
fi
echo
echo "Not done for you: the Claude Code PostToolUse hook. Merge install/hooks.json into ~/.claude/settings.json;"
echo "any flavour's CLI serves it. Earlier Stop and session hooks for bridge can go: they now do nothing."
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "note: ~/.local/bin is not on your PATH" ;; esac
