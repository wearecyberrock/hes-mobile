#!/data/data/com.termux/files/usr/bin/bash
# HES agent CLIs in Termux: one-shot setup.
#
# Run in Termux (HES copies this line for you: System → Agent CLIs → SET UP TERMUX):
#   curl -fsSL https://raw.githubusercontent.com/wearecyberrock/hes-mobile/main/tools/termux/setup.sh | bash
#
# What it does:
#   1. Installs Node.js, Python and the CLIs: Claude Code and Gemini CLI (Codex only with --codex; it is flaky on Android).
#   2. Lets HES start commands here (allow-external-apps = true), and keeps Termux awake (termux-wake-lock).
#   3. Installs the HES Android toolkit MCP and gets its token from HES (HES must be open on the Agent CLIs page).
#   4. Registers the toolkit with Claude Code and Gemini CLI, and writes ~/.hes/run-agent.sh, which HES calls.
# You then log in to each CLI yourself, with your own subscription: run `claude` and `gemini` once.
# HES never sees those logins.
set -euo pipefail

WITH_CODEX=0
for a in "$@"; do [ "$a" = "--codex" ] && WITH_CODEX=1; done
RAW="https://raw.githubusercontent.com/wearecyberrock/hes-mobile/main"
HES_DIR="$HOME/.hes"
mkdir -p "$HES_DIR" "$HOME/.termux"

say() { printf '\n\033[1;35m▶ %s\033[0m\n' "$*"; }

say "Packages (Node.js, Python, curl)"
pkg update -y >/dev/null 2>&1 || true
pkg install -y nodejs-lts python curl termux-api >/dev/null 2>&1 || pkg install -y nodejs python curl

say "Let HES start commands in Termux"
PROPS="$HOME/.termux/termux.properties"
touch "$PROPS"
if grep -q '^ *allow-external-apps' "$PROPS"; then
  sed -i 's/^ *allow-external-apps.*/allow-external-apps = true/' "$PROPS"
else
  echo 'allow-external-apps = true' >> "$PROPS"
fi
termux-reload-settings 2>/dev/null || true

say "Keep Termux awake while agents run"
termux-wake-lock 2>/dev/null || echo "  (termux-wake-lock needs the Termux:API app; HES also asks Android to keep it awake)"

say "Claude Code and Gemini CLI"
npm install -g @anthropic-ai/claude-code @google/gemini-cli 2>&1 | tail -2 || echo "  npm install had trouble: re-run this script, or install them by hand"
if [ "$WITH_CODEX" = 1 ]; then
  npm install -g @openai/codex 2>&1 | tail -2 || echo "  Codex did not install (it is flaky on Android; skip it)"
fi

say "HES Android toolkit (MCP)"
curl -fsSL "$RAW/tools/android-toolkit/android_toolkit_mcp.py" -o "$HES_DIR/android_toolkit_mcp.py"
chmod +x "$HES_DIR/android_toolkit_mcp.py"
TOKEN="$(curl -fsS --max-time 5 http://127.0.0.1:8765/pair 2>/dev/null || true)"
if [ -n "$TOKEN" ] && [ "${#TOKEN}" -ge 32 ]; then
  printf '%s' "$TOKEN" > "$HES_DIR/token"
  chmod 600 "$HES_DIR/token"
  echo "  Paired with HES."
else
  echo "  Could not pair: open HES → System → Agent CLIs, turn the phone toolkit on, tap SET UP TERMUX, then run this again."
fi

PY="$(command -v python3 || command -v python)"
cat > "$HES_DIR/mcp.json" <<JSON
{"mcpServers": {"hes-android": {"command": "$PY", "args": ["$HES_DIR/android_toolkit_mcp.py"], "env": {"PHONE_ROUTE": "hes", "HES_TOKEN_FILE": "$HES_DIR/token"}}}}
JSON

# Gemini CLI reads ~/.gemini/settings.json; "trust" lets it use only this server's tools without a prompt each time.
mkdir -p "$HOME/.gemini"
"$PY" - "$HOME/.gemini/settings.json" "$PY" "$HES_DIR" <<'PYEOF'
import json, os, sys
path, py, hes = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    cfg = json.load(open(path))
except Exception:
    cfg = {}
cfg.setdefault("mcpServers", {})["hes-android"] = {
    "command": py, "args": [f"{hes}/android_toolkit_mcp.py"],
    "env": {"PHONE_ROUTE": "hes", "HES_TOKEN_FILE": f"{hes}/token"}, "trust": True,
}
json.dump(cfg, open(path, "w"), indent=2)
PYEOF

cat > "$HES_DIR/run-agent.sh" <<'SH'
#!/data/data/com.termux/files/usr/bin/bash
# Called by HES through Termux RUN_COMMAND: run-agent.sh <claude|gemini|agy|codex>, prompt on stdin, answer on stdout.
CLI="${1:-claude}"
PROMPT="$(cat)"
HES_DIR="$HOME/.hes"
termux-wake-lock 2>/dev/null || true
cd "$HES_DIR"
case "$CLI" in
  claude)
    # Only the HES phone toolkit is allowed without asking; nothing else runs unattended.
    exec claude -p "$PROMPT" --mcp-config "$HES_DIR/mcp.json" --allowedTools "mcp__hes-android" --output-format text ;;
  gemini)
    exec gemini -p "$PROMPT" ;;
  codex)
    exec codex exec --skip-git-repo-check "$PROMPT" ;;
  agy)
    exec agy -p "$PROMPT" --output-format text --disable-slash-commands ;;
  *)
    echo "Unknown CLI: $CLI" >&2; exit 2 ;;
esac
SH
chmod +x "$HES_DIR/run-agent.sh"

say "Done"
cat <<TXT
Next, once each:
  claude        # log in with your Claude subscription, then /exit
  gemini        # log in with your Google account, then /quit
Then in Android Settings → Apps → Termux and HES → Battery: Unrestricted (so agents are not killed mid-task).
In HES: PocketStrike / PrivateLM / PrivateAgent → BRAIN → CLI (TERMUX).
TXT
