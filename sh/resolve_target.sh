#!/bin/bash

# run / runall / runi / stress / accept で共通の対象ファイル自動判定ロジック。
# 引数あり: 拡張子指定 or 拡張子なしの basename で .cpp/.py を判定
# 引数なし: <フォルダ名>.cpp/.py と <フォルダ名><数字>.cpp/.py(解きなおし・別解用)のうち
#           最後に保存したもの → *.cpp/*.py が1つだけ、の順で判定
# 上記の候補が複数あるときは、どれを選んだかを標準エラーに [target] 行で表示する
# (標準出力は選んだファイル名を返すのに使うため)。

# 保存時刻の差がこの秒数以内なら「同時」とみなし、番号の大きい方を選ぶ。
# git clone / pull 直後は全ファイルがほぼ同時刻になり、保存順が分からないため。
RESOLVE_TARGET_TIE_SEC=2

# カレントディレクトリの候補を1行ずつ出力する。
_target_candidates() {
    local dir_name file stem suffix
    dir_name="$(basename "$PWD")"
    for file in *.cpp *.py; do
        [ -f "$file" ] || continue
        stem="${file%.*}"
        [[ "$stem" == "$dir_name"* ]] || continue
        suffix="${stem#"$dir_name"}"
        [[ "$suffix" =~ ^[0-9]*$ ]] && echo "$file"
    done
    return 0
}

_target_number() {
    local stem="${1%.*}" dir_name
    dir_name="$(basename "$PWD")"
    local suffix="${stem#"$dir_name"}"
    echo "$((10#${suffix:-0}))"
}

# 引数: 選んだファイル 選んだ理由 候補...
_print_target() {
    local chosen="$1" reason="$2" file others=""
    shift 2
    for file in "$@"; do
        [ "$file" = "$chosen" ] || others="$others $file"
    done
    [ -n "$others" ] || return 0

    local color="" dim="" reset=""
    if [ -t 2 ] && [ -z "${NO_COLOR:-}" ]; then
        color=$'\033[1;36m'; dim=$'\033[2m'; reset=$'\033[0m'
    fi
    echo "${color}[target] $chosen${reset} ($reason, 保存 $(date -r "$chosen" '+%m/%d %H:%M:%S'))${dim} 他:$others${reset}" >&2
}

# 最後に保存した候補を選ぶ。
_newest_target() {
    local file mtime newest=0 best="" best_num=-1 num near=0 ambiguous=false
    for file in "$@"; do
        mtime="$(date -r "$file" +%s)"
        [ "$mtime" -gt "$newest" ] && newest="$mtime"
    done
    for file in "$@"; do
        mtime="$(date -r "$file" +%s)"
        [ $((newest - mtime)) -le "$RESOLVE_TARGET_TIE_SEC" ] || continue
        near=$((near + 1))
        num="$(_target_number "$file")"
        if [ "$num" -gt "$best_num" ]; then
            best="$file"; best_num="$num"; ambiguous=false
        elif [ "$num" -eq "$best_num" ]; then
            ambiguous=true
        fi
    done
    if $ambiguous; then
        echo "error: cannot decide which file is newer: $*. specify file." >&2
        return 1
    fi
    if [ "$near" -gt 1 ]; then
        _print_target "$best" "保存時刻が同じため番号の大きい方" "$@"
    else
        _print_target "$best" "最後に保存" "$@"
    fi
    echo "$best"
}

resolve_target() {
    local target file
    local -a candidates=()
    while IFS= read -r file; do
        candidates+=("$file")
    done < <(_target_candidates)

    if [ -z "${1:-}" ] && [ "${#candidates[@]}" -gt 0 ]; then
        _newest_target "${candidates[@]}"
        return
    fi

    target="$(_resolve_target_by_name "${1:-}")" || return 1
    for file in ${candidates[@]+"${candidates[@]}"}; do
        if [ "$file" = "$target" ]; then
            _print_target "$target" "指定" "${candidates[@]}"
        fi
    done
    echo "$target"
}

_resolve_target_by_name() {
    local arg="${1:-}"
    local base=""
    local prefer=""

    if [ -n "$arg" ]; then
        case "$arg" in
            *.cpp) prefer="cpp" ;;
            *.py)  prefer="py" ;;
        esac
        base="${arg%.cpp}"
        base="${base%.py}"

        local cpp="$base.cpp"
        local py="$base.py"

        if [ "$prefer" = "cpp" ]; then
            [ -f "$cpp" ] || { echo "error: $cpp not found." >&2; return 1; }
            echo "$cpp"
            return 0
        fi
        if [ "$prefer" = "py" ]; then
            [ -f "$py" ] || { echo "error: $py not found." >&2; return 1; }
            echo "$py"
            return 0
        fi

        if [ -f "$cpp" ] && [ ! -f "$py" ]; then
            echo "$cpp"
            return 0
        fi
        if [ -f "$py" ] && [ ! -f "$cpp" ]; then
            echo "$py"
            return 0
        fi
        if [ -f "$cpp" ] && [ -f "$py" ]; then
            echo "error: both $cpp and $py exist. specify extension." >&2
            return 1
        fi

        echo "error: $cpp or $py not found." >&2
        return 1
    fi

    shopt -s nullglob
    local cpp_files=( *.cpp )
    local py_files=( *.py )
    local total=$(( ${#cpp_files[@]} + ${#py_files[@]} ))
    if [ "$total" -eq 1 ]; then
        if [ "${#cpp_files[@]}" -eq 1 ]; then
            echo "${cpp_files[0]}"
        else
            echo "${py_files[0]}"
        fi
        return 0
    fi
    if [ "$total" -eq 0 ]; then
        echo "error: no target .cpp/.py found." >&2
    else
        echo "error: multiple .cpp/.py files found. specify file." >&2
    fi
    return 1
}
