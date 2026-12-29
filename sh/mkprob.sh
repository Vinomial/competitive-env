#!/bin/bash
set -euo pipefail

# 使い方チェック
if [ $# -lt 2 ]; then
    echo "usage: mkprob <cpp|py> <problem_name>"
    echo "example: mkprob cpp abc365_a"
    exit 1
fi

LANG="$1"
FULL="$2"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE_CPP="$SCRIPT_DIR/../templates/cpp_template.cpp"

. "$SCRIPT_DIR/mkprob_core.sh"

mkprob_create_one "$LANG" "$FULL" "$TEMPLATE_CPP"

# 問題名と一致する zip が Downloads にあれば、サンプルも続けて取り込む。
# 失敗しても問題フォルダは作れているので、mkprob 自体は成功扱いにする。
status=0
(cd "$FULL" && "$SCRIPT_DIR/fetchsample" --by-name) || status=$?
if [ "$status" -eq 3 ]; then
    echo "サンプルは未取得です (Downloads に $FULL.zip がありません)。DL 後に fetchsample を実行してください。"
elif [ "$status" -ne 0 ]; then
    echo "warning: サンプルの取り込みに失敗しました。" >&2
fi
