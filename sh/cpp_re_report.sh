#!/bin/bash

# handle_abort=1: _GLIBCXX_DEBUG や assert の abort でも呼び出し履歴を出させ、行番号を取れるようにする。
cpp_re_export_sanitizer_options() {
    export ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0:halt_on_error=1:handle_abort=1}"
    export UBSAN_OPTIONS="${UBSAN_OPTIONS:-print_stacktrace=1:halt_on_error=1}"
}

cpp_re_describe_status() {
    local status="$1"

    case "$status" in
        134) echo "abort/assert/_GLIBCXX_DEBUG による停止の可能性" ;;
        136) echo "0除算などの算術例外(SIGFPE)の可能性" ;;
        137) echo "メモリ超過や外部 kill の可能性" ;;
        139) echo "Segmentation fault: 範囲外アクセス、nullptr、破壊済みメモリ参照などの可能性" ;;
        *) echo "終了コード $status で停止" ;;
    esac
}

cpp_re_describe_error() {
    local status="$1"
    local errfile="$2"

    if [ -s "$errfile" ]; then
        local detail
        if grep -Eq "in an empty container|Assertion '!this->empty\(\)'" "$errfile"; then
            detail="$(tr '\n' ' ' < "$errfile" | grep -oE '::(back|front|top|pop|pop_back|pop_front)\(\)' | head -n 1)"
            detail="${detail#::}"
            echo "空のコンテナに ${detail:-back() や pop() など} を呼んだ"
            return
        fi
        detail="$(tr -s '\n ' ' ' < "$errfile" | sed -nE 's/.*out-of-bounds index (-?[0-9]+), but container only holds ([0-9]+) elements.*/範囲外アクセス: 添字 \1 (要素数 \2)/p')"
        if [ -n "$detail" ]; then
            echo "$detail"
            return
        fi
        if grep -Eq "AddressSanitizer: stack-overflow" "$errfile"; then
            echo "スタックオーバーフロー: 再帰が止まらない・深すぎる、または巨大なローカル配列の可能性"
            return
        fi
        if grep -Eq "attempt to .*iterator" "$errfile"; then
            echo "無効なイテレータの使用 (end() の参照や、無効になったイテレータなど) の可能性"
            return
        fi
        if grep -Eiq "attempt to subscript container with out-of-bounds index|subscript.*out-of-bounds|index .* out of bounds|container-overflow|AddressSanitizer: .*buffer-overflow" "$errfile"; then
            echo "配列・vector などの範囲外アクセスの可能性"
            return
        fi
        if grep -Eiq "heap-use-after-free|stack-use-after-return|stack-use-after-scope|use-after-poison" "$errfile"; then
            echo "解放後/寿命切れメモリへのアクセスの可能性"
            return
        fi
        if grep -Eiq "signed integer overflow" "$errfile"; then
            echo "符号付き整数オーバーフロー"
            return
        fi
        if grep -Eiq "division by zero|division-by-zero" "$errfile"; then
            echo "0除算"
            return
        fi
        if grep -Eiq "load of null pointer|store to null pointer|null pointer" "$errfile"; then
            echo "nullptr 参照の可能性"
            return
        fi
        if grep -Eiq "std::out_of_range|out_of_range" "$errfile"; then
            echo "out_of_range 例外: 範囲外アクセスや存在しない要素取得の可能性"
            return
        fi
        if grep -Eiq "std::bad_alloc|bad_alloc" "$errfile"; then
            echo "メモリ確保失敗の可能性"
            return
        fi
        if grep -Eq "Assertion .* failed" "$errfile"; then
            echo "assert 失敗: $(grep -oE "Assertion .* failed" "$errfile" | head -n 1)"
            return
        fi
        if grep -Eq "^(free\(\)|malloc\(\)|double free|corrupted|munmap_chunk\(\))|attempting double-free" "$errfile"; then
            echo "メモリ破壊 (範囲外への書き込みや、消しすぎなど) の可能性"
            return
        fi
        if grep -Eq "AddressSanitizer: ABRT" "$errfile"; then
            cpp_re_describe_status 134
            return
        fi
        if grep -Eiq "AddressSanitizer:DEADLYSIGNAL|Segmentation fault" "$errfile"; then
            echo "Segmentation fault: 範囲外アクセス、nullptr、破壊済みメモリ参照などの可能性"
            return
        fi
    fi

    cpp_re_describe_status "$status"
}

# 自分で出したデバッグ出力だけを残す(実行時ライブラリ・sanitizer・シェルの定型文は除く)。
# 全文は呼び出し元が残すエラーファイルで確認する。長い場合は先頭だけ表示する。
CPP_RE_STDERR_LINES="${CPP_RE_STDERR_LINES:-10}"

cpp_re_user_stderr() {
    local errfile="$1"

    awk '
        /^\/usr\/include\/.*:[0-9]+:/ || /^=+$/ || /^=+[0-9]+=+/ ||
        /^AddressSanitizer/ || /: runtime error: / { exit }
        /: line [0-9]+: +[0-9]+ .*(Aborted|Segmentation fault|Floating point exception|Killed|Illegal instruction|Trace\/breakpoint trap|Bus error)/ { next }
        /^(free\(\)|malloc\(\)|double free|corrupted |munmap_chunk\(\))/ { next }
        /^terminate called / || /^  what\(\): / { next }
        /: Assertion .* failed\.$/ { next }
        { print }
    ' "$errfile"
}

cpp_re_print_user_stderr() {
    local errfile="$1"
    local content total

    content="$(cpp_re_user_stderr "$errfile")"
    [ -n "$content" ] || return 1

    total="$(printf '%s\n' "$content" | wc -l)"
    echo "  stderr:"
    printf '%s\n' "$content" | head -n "$CPP_RE_STDERR_LINES" | sed 's/^/    /'
    if [ "$total" -gt "$CPP_RE_STDERR_LINES" ]; then
        echo "    ... (残り $((total - CPP_RE_STDERR_LINES)) 行)"
    fi
}

cpp_re_extract_location() {
    local errfile="$1"
    local source="${2:-}"
    local source_base=""

    if [ -n "$source" ]; then
        source_base="${source##*/}"
        source_base="${source_base%.cpp}.cpp"
    fi

    awk -v base="$source_base" '
        {
            line = $0
            while (match(line, /[^[:space:]()]+\.cpp:[0-9]+(:[0-9]+)?/)) {
                loc = substr(line, RSTART, RLENGTH)
                file = loc
                sub(/:[0-9]+(:[0-9]+)?$/, "", file)
                name = file
                sub(/^.*\//, "", name)

                if (base == "" || name == base) {
                    print loc
                    found = 1
                    exit
                }
                if (fallback == "" && file !~ /^\/usr\// && file !~ /^\/lib\//) {
                    fallback = loc
                }

                line = substr(line, RSTART + RLENGTH)
            }
        }
        END {
            if (!found && fallback != "") {
                print fallback
            }
        }
    ' "$errfile"
}

cpp_re_print_source_snippet() {
    local location="$1"
    local source="${2:-}"
    local file line start end current text

    file="${location%%:*}"
    line="${location#*:}"
    line="${line%%:*}"

    if [ ! -f "$file" ] && [ -n "$source" ]; then
        file="${source%.cpp}.cpp"
    fi
    if [ ! -f "$file" ] || ! [[ "$line" =~ ^[0-9]+$ ]]; then
        return 1
    fi

    start=$((line - 1))
    if [ "$start" -lt 1 ]; then
        start=1
    fi
    end=$((line + 1))

    current="$start"
    sed -n "${start},${end}p" "$file" | while IFS= read -r text; do
        if [ "$current" -eq "$line" ]; then
            printf '    %s> %4d | %s%s\n' "${C_RED:-}" "$current" "$text" "${C_RESET:-}"
        else
            printf '      %4d | %s\n' "$current" "$text"
        fi
        current=$((current + 1))
    done
}

cpp_re_print_location() {
    local errfile="$1"
    local source="${2:-}"
    local location

    location="$(cpp_re_extract_location "$errfile" "$source")"
    if [ -z "$location" ]; then
        return 1
    fi

    echo "  場所: ${location##*/}"
    cpp_re_print_source_snippet "$location" "$source" || true
}

# RE 1件分のまとめ。原因 → 場所(前後1行) の順に出す。場所が取れなければ 1 を返す。
cpp_re_print_report() {
    local status="$1"
    local errfile="$2"
    local source="${3:-}"

    echo "  原因: $(cpp_re_describe_error "$status" "$errfile")"
    cpp_re_print_location "$errfile" "$source"
}

# debug / trace build。警告は通常ビルドで表示済みなので、失敗したときだけ出力を見せる。
cpp_re_build() {
    local exe="$1"
    local source="$2"
    local mode="$3"
    local log

    if ! log="$(CPP_OUT="$exe" "$SCRIPT_DIR/build.sh" "$source" "$mode" 2>&1)"; then
        printf '%s\n' "$log"
        echo "  $mode build に失敗しました"
        return 1
    fi
}

# RE したケースを debug build (だめなら trace build) で再実行し、結果を1つにまとめて表示する。
#   $1: 元の終了コード  $2: 元の stderr  $3: debug の stderr 保存先  $4: trace の stderr 保存先
#   $5: 再実行に使う関数名。「実行ファイル」「stderr の保存先」の2引数で呼ぶ。
cpp_re_diagnose() {
    local status="$1" errfile="$2" debug_err="$3" trace_err="$4"
    local runner="$5"
    local best_status="$status" best_err="$errfile" note="" run_status

    cpp_re_print_user_stderr "$errfile"
    local shown=$?

    if $DEBUG_RETRY && [ -n "$DEBUG_SOURCE" ] && [ "$RUN_EXE" != "$DEBUG_EXE" ]; then
        if ${DEBUG_READY:-false} || cpp_re_build "$DEBUG_EXE" "$DEBUG_SOURCE" debug; then
            DEBUG_READY=true
            "$runner" "$DEBUG_EXE" "$debug_err"
            run_status=$?
            [ $shown -eq 0 ] || cpp_re_print_user_stderr "$debug_err"
            if [ $run_status -ne 0 ]; then
                best_status=$run_status
                best_err="$debug_err"
            else
                note="debug build では再現しませんでした (未初期化変数や、最適化で変わる未定義動作の可能性)"
            fi
        fi
    fi

    # 場所が分からないときだけ trace build を試す
    if [ -z "$(cpp_re_extract_location "$best_err" "$DEBUG_SOURCE")" ] &&
        [ -n "$DEBUG_SOURCE" ] && [ "$RUN_EXE" != "$TRACE_EXE" ]; then
        if ${TRACE_READY:-false} || cpp_re_build "$TRACE_EXE" "$DEBUG_SOURCE" trace; then
            TRACE_READY=true
            "$runner" "$TRACE_EXE" "$trace_err"
            run_status=$?
            if [ $run_status -ne 0 ] && [ -n "$(cpp_re_extract_location "$trace_err" "$DEBUG_SOURCE")" ]; then
                best_status=$run_status
                best_err="$trace_err"
                note=""
            fi
        fi
    fi

    cpp_re_print_report "$best_status" "$best_err" "$DEBUG_SOURCE" || echo "  場所: 取得できませんでした"
    [ -z "$note" ] || echo "  補足: $note"
}
