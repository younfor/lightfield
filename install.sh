#!/bin/bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
CLI_SRC="$REPO_DIR/skills/lightfield/scripts/lightfield-cli"
SKILL_SRC="$REPO_DIR/skills/lightfield"

chmod +x "$CLI_SRC"
mkdir -p "$HOME/.local/bin"
ln -sfn "$CLI_SRC" "$HOME/.local/bin/lightfield-cli"
echo "Linked CLI:   $HOME/.local/bin/lightfield-cli -> $CLI_SRC"

for skills_dir in "$HOME/.agents/skills" "$HOME/.claude/skills" "$HOME/.codex/skills" "$HOME/.gemini/config/skills"; do
    if [ -d "$skills_dir" ] || [ "$skills_dir" = "$HOME/.agents/skills" ]; then
        mkdir -p "$skills_dir"
        if [[ "$skills_dir" == "$HOME/.gemini/config/skills" && ( -e "$skills_dir/lightfield" || -L "$skills_dir/lightfield" ) ]]; then
            echo "Keeping existing Skill: $skills_dir/lightfield"
            continue
        fi
        ln -sfn "$SKILL_SRC" "$skills_dir/lightfield"
        echo "Linked Skill: $skills_dir/lightfield -> $SKILL_SRC"
    fi
done

echo "Pre-compiling native macOS lightfield-host..."
"$HOME/.local/bin/lightfield-cli" build
echo "Done. Try: lightfield-cli render --preview --slow"
