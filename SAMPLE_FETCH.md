# サンプル取得パイプライン仕様（`fetchsample` / `fetchcontest` / `unzips`）

問題ページの入出力サンプルをブラウザから取得し、WSL側の問題フォルダに自動展開する仕組みの仕様書です。
`sh/fetchsample` / `sh/fetchcontest` / `sh/unzips` の**現在の実装内容**をまとめています。

---

## 1. 全体の流れ

```
[Windows: ブラウザ拡張]                [WSL: fetchsample]              [WSL: unzips]
atcoder-sample-downloader          ①問題名のzipを問題フォルダへmv   ②古いサンプルを消してsamples/へ展開
問題ページで「Sample DL」            （問題名との一致は問わない）      ③重複サンプルを削除
  ↓                                                                   ④sample-0をin.txt/out.txtへコピー
zipが                                                                 ⑤zipを削除（デフォルト）
Windows側 Downloads に保存
```

- ブラウザ(Chrome/Edge)はWindows側で動くため、拡張機能が保存するzipもWindows側の `Downloads` フォルダに置かれる
- `fetchsample` はDownloads内の `<問題名>.zip` をWSL側から `/mnt/c/...` 経由で見つけ出し、カレントディレクトリ（問題フォルダ）に取り込む。無ければ**最終更新日時が最も新しいzip**を使う
- `mkprob` は問題を作った後に `fetchsample --by-name` を呼び、`<問題名>.zip` があるときだけ自動で取り込む
- 実際の展開・整形処理は `unzips` に委譲される（`fetchsample` は最後に `exec unzips "./$NAME.zip"` を呼ぶだけ）

---

## 2. `fetchsample`

### 2-1. 使い方

```bash
fetchsample [--by-name|--latest] [problem_name]
```

- 引数省略時: カレントディレクトリ名（`basename "$PWD"`）を問題名として使う
- `--by-name`: `<問題名>.zip` だけを対象にする。無ければ何もせず終了コード 3（`mkprob` が使う）
- `--latest`: 名前も既存の `samples/` も見ずに、最新のzipを使う
- `--help` / `-h`: 使い方を表示して終了

### 2-2. Windows Downloadsフォルダの解決（`resolve_downloads_dir`）

1. `/mnt/c/Users/$USER/Downloads` が存在すればそれを使う
   - `$USER` はWSL側のユーザー名。Windows側のユーザー名と一致していれば、これだけで解決する
2. 存在しない場合、`cmd.exe /c "echo %USERPROFILE%"` を呼んでWindows側のプロファイルパス
   （例: `C:\Users\sora2`）を取得し、`wslpath -u` でWSLパスに変換した上で
   `<変換後のパス>/Downloads` を試す
   （WSLのユーザー名とWindowsのユーザー名が異なる環境向けのフォールバック。
   `%USERNAME%`（表示名）ではなく `%USERPROFILE%`（実際のフォルダパス）を使うのは、
   Windowsアカウントを後から改名した場合に表示名とプロファイルフォルダ名がズレる
   ことがあるため）
3. どちらも見つからなければ `error: could not locate Windows Downloads folder.` を出して終了

### 2-3. zipファイルの特定と取り込み

1. Downloads内の `*.zip` `*.ZIP` を列挙する
   - 1件も無ければ `error: no zip files found in <Downloads>.` で終了
2. 次の順で選ぶ（確認プロンプトは無い）
   1. `<問題名>.zip`（ブラウザが付ける `<問題名> (1).zip` なども含む）があれば、その中で最新のもの
   2. 無く、`samples/` に `.in` が既にあれば、何もせずエラーで終了（無関係なzipで上書きしないため）
   3. どちらでもなければ、名前に関係なく**更新日時が最も新しいzip**
3. `./<problem_name>.zip` という名前でカレントディレクトリへ `mv`
   （`[MV] <元パス> -> ./<問題名>.zip`。元のファイル名がなんであれ、問題名にリネームされる点に注意）
4. 取り込んだ `./<problem_name>.zip` を引数に `unzips` を呼び出して終了（`exec` のためプロセスが置き換わる＝以降は`unzips`の仕様がそのまま適用される）

### 2-4. 注意点

- 常に「問題フォルダの中で」実行する想定（複数問題フォルダをまたいだ一括処理はできない。
  コンテスト単位の一括処理は次章の`fetchcontest`、zip単位の一括展開は4章の`unzips`単体呼び出しで対応）
- `<問題名>.zip` が無いときは**最新のzipを使う**ため、Sample DL後すぐに`fetchsample`を叩かないと、
  別の問題のzipや古いzipを誤って取り込む可能性がある（確認プロンプトは無い）

---

## 3. `fetchcontest`

`mkcontest` で作ったコンテストルート（`abc999/abc999_a/`, `abc999_b/`, ... という構成）、
または**その中の問題フォルダ**（`abc999_a` 等。`mkcontest` 直後のcd先のまま実行できる）で
実行する、コンテスト単位の一括版。`fetchsample`と異なり、Downloads内のzipを
**問題名で照合して**該当する問題フォルダへ振り分ける（「最新のzip」方式ではない）。

### 3-1. 使い方

```bash
fetchcontest
```

- 引数なし。カレントディレクトリ名（`basename "$PWD"`、例: `abc999`）をコンテストの
  接頭辞として使う
- `--help` / `-h`: 使い方を表示して終了

### 3-2. Windows Downloadsフォルダの解決

`fetchsample`と共通のロジック（`sh/downloads_dir.sh`、2-2節と同じ）を使う。

### 3-3. zipファイルの特定と振り分け

1. カレントディレクトリ直下の `<contest_prefix>_*` にマッチするディレクトリを列挙する
   （カレントディレクトリ名を接頭辞として使う）
   - 1件も無い場合、カレントディレクトリ名が `<親ディレクトリ名>_*` の形なら
     **問題フォルダ内からの実行**とみなし、親のコンテストルートへ上がって同じ列挙をやり直す
     （呼び出し元シェルのカレントディレクトリは変わらない）
   - それでも1件も無ければ `error: no problem folders (<prefix>_*) found in <cwd>.` で終了
2. 各問題フォルダについて、Downloads内に `<問題フォルダ名>.zip` があるか探す
   （`fetchsample`と違い、**ファイル名と問題名の一致を必須とする**）
   - 見つかった場合: `<問題フォルダ>/<問題フォルダ名>.zip` として `mv`
     （`[MV] <元パス> -> <問題フォルダ>/<問題フォルダ名>.zip`）
   - 見つからなかった場合: その問題はスキップし、末尾で一覧警告する（処理は継続）
3. 1件もマッチしなかった場合は
   `error: no matching zip files found in <Downloads> for <prefix>_*.zip.` で終了
4. 1件以上取り込めた場合、`unzips`（引数なし）を呼び出して一括展開する
   （4-2節の「1階層下まで探索」の挙動がそのまま使われる）
5. 最後に `<取り込めた数> / <問題フォルダ数>` の結果と、
   見つからなかった問題があれば `warning: zip が見つからなかった問題: <一覧>` を表示する

### 3-4. 注意点

- コンテストの全問題ページを開いて Sample DL を済ませてから実行する想定
  （未訪問のページの分は取り込めず、スキップされる）
- `fetchsample`と違い**問題名との一致が必須**なので、ブラウザ拡張がファイル名を
  `<問題フォルダ名>.zip`と一致する形で保存している必要がある

---

## 4. `unzips`

### 4-1. 使い方

```bash
unzips [--keep] [zip_file ...]
```

- 引数なし: カレントディレクトリの `*.zip` `*.ZIP` を対象にする
  - カレントに1件も無ければ、1階層下（`*/*.zip` `*/*.ZIP`）まで探索する
    （コンテストルート、例: `~/atcoder/abc999/` で実行し、配下の各問題フォルダに落ちているzipをまとめて処理する用途）
  - それでも1件も見つからなければ `error: no zip files found.` で終了
- 引数あり: 指定したzipファイルのみを対象にする（存在しなければ `warning: skip (not found): <path>` で読み飛ばす）
- `--keep`: 展開後にzipファイルを**削除しない**（デフォルトは削除）
- `--rm`: 明示的に削除する（デフォルトと同じ挙動。`--keep`と併用した場合は最後に指定した方が勝つ）
- 前提コマンド: `unzip`（無ければ `error: unzip command not found.` で終了）

### 4-2. 展開先の決定

対象zipのパスにディレクトリ区切り(`/`)が含まれるかどうかで展開先が変わります。

| 対象zip | 展開先(`dest`) | サンプル0コピー先(`target_dir`) |
|---|---|---|
| `./foo.zip`（同一ディレクトリ内） | `./samples/` | `.` |
| `abc999_a/foo.zip`（1階層下） | `abc999_a/samples/` | `abc999_a` |

つまり `abc999/` で一括実行した場合、各問題フォルダの `samples/` にそれぞれ正しく振り分けられます。

展開前に、前回のサンプルが残って混ざらないよう次の処理を行います。

1. `unzip -t` でzipが壊れていないか確認する。壊れていれば `error: broken zip: ...` を出し、既存のサンプルを消さずに終了
2. `<dest>` 直下の `〜-<数字>.in` / `〜-<数字>.out` と、デバッグ出力の残り（`*.tmp.debug` / `*.tmp.debug.err`）を削除する
   - 1件以上消したら `[CLEAN] removed <件数> old file(s) in <dest>/` を表示
   - 自分で追加したケースも、`sample-5.in` のような名前だと消える。残したい場合は `my.in` のように末尾が `-<数字>` でない名前にする

その後の展開は `unzip -o <zip> -d <dest>`（`-o`: 確認なしで上書き）。

### 4-3. サンプルファイルの重複排除（`dedup_samples_dir`）

同じ内容のサンプルが番号違いで重複しているケース（AtCoderのzip構成でまれに発生）を取り除きます。

1. `<dest>/*.in` を列挙
2. ファイル名が `...-<数字>.in` の形式（例: `sample-0.in`）でなければスキップ（番号が取れないファイルは対象外）
3. 対応する `.out`（無い場合もあり得る）とペアで、内容のハッシュを計算
   - `sha256sum` → 無ければ `shasum -a 256` → 無ければ `cksum` の優先順で使用
   - ハッシュ対象: `in`の内容 + 区切り + `out`の内容（`out`が無ければ`__NO_OUT__`という印を使う）
4. 同一ハッシュを持つペアが複数あれば、**番号が小さいものだけ残し、それ以外(番号が大きい重複)を削除**
   - 削除時は `[DEDUP] removed duplicate: <相対パス>` を表示
5. 番号が取れるファイルが1つも無ければ何もしない

### 4-4. `in.txt` / `out.txt` の上書き（`overwrite_io_from_sample0`）

1. `<dest>` 内で番号が `0` のサンプル（例: `sample-0.in`）を探す
   - 見つからなければ `warning: sample-0 not found in <dest>; skip in.txt/out.txt update.` で何もせず終了
2. 対応する `.out` が無ければ `warning: sample-0.out not found for <in>; skip in.txt/out.txt update.` で終了
3. 両方あれば `<target_dir>/in.txt` と `<target_dir>/out.txt` にコピー（上書き）
   - `[SET] <target_dir>/in.txt <target_dir>/out.txt <- <元のベース名>` を表示
   - これが `run`（引数無し実行）で使われる入出力になる

### 4-5. zipファイルの削除

- デフォルト（`--keep`未指定）: 展開成功後に対象zipを削除（`[RM] <zip>`）
- `--keep`指定時: 削除せず残す

### 4-6. 複数zip指定時の挙動

複数のzip（または glob で複数マッチ）が対象になった場合、**1つずつ順番に**上記4-2〜4-5の処理が行われます。途中で1つでも失敗すると（zipが壊れている、`unzip`がエラーを返した場合）、スクリプト全体がその時点で停止します。

同じフォルダに複数のzipがある場合、展開のたびに古いサンプルを消すため、最後に処理したzipのサンプルだけが残ります。

---

## 5. 前提とする入力zipの中身の形式

`unzips` は、zip展開後に得られるファイル名が次の形式であることを前提にしています。

```
sample-0.in
sample-0.out
sample-1.in
sample-1.out
...
```

（`sample-` の部分は任意の文字列でよく、末尾が `-<数字>.in` / `-<数字>.out` になっていれば認識される。これはブラウザ拡張 [atcoder-sample-downloader](https://github.com/Vinomial/personal-browser-tools/tree/main/extensions/atcoder-sample-downloader) が生成するzipの構成に合わせたもの）

---

## 6. 依存環境

- `bash`（`set -euo pipefail` 前提のスクリプト）
- `unzip` コマンド
- WSL上で `/mnt/c/...` によるWindowsファイルシステムへのアクセスが有効なこと
- （Downloadsパス解決のフォールバックで）`cmd.exe` / `wslpath` がWSLから呼び出せること（WSLに標準で同梱）
- （重複排除で）`sha256sum` / `shasum` / `cksum` のいずれか（Ubuntuなら`sha256sum`が標準で入っている）

---

## 7. エラー・警告メッセージ一覧

| メッセージ | 発生元 | 意味・対処 |
|---|---|---|
| `could not locate Windows Downloads folder.` | fetchsample / fetchcontest | `/mnt/c/Users/<user>/Downloads` が見つからない。WSLのマウント設定を確認 |
| `no zip files found in <Downloads>.` | fetchsample | Downloadsが空。ブラウザ拡張でのDLができているか確認 |
| `no problem folders (<prefix>_*) found in <cwd>.` | fetchcontest | コンテストルートに `<prefix>_*` フォルダが無い（`mkcontest` で作った構成か確認） |
| `no matching zip files found in <Downloads> for <prefix>_*.zip.` | fetchcontest | 該当する問題のzipが1件もDownloadsに無い |
| `zip が見つからなかった問題: <一覧>` | fetchcontest | 一部の問題だけSample DLし忘れている（警告のみ、処理は継続） |
| `unzip command not found.` | unzips | `sudo apt install unzip` 等が必要 |
| `broken zip: <path> (existing samples are kept)` | unzips | zipが壊れている。既存のサンプルは残っているので、DLし直して再実行 |
| `no zip files found.` | unzips | カレント/1階層下にzipが無い |
| `skip (not found): <path>` | unzips | 引数で明示したzipが存在しない |
| `sample-0 not found in ...; skip in.txt/out.txt update.` | unzips | zipの中に番号0のサンプルが無かった |
| `sample-0.out not found for ...; skip in.txt/out.txt update.` | unzips | 番号0の`.in`はあるが`.out`が無かった |

---

## 8. 使用例

問題フォルダ内で単体実行（通常のワークフロー）:

```bash
cd ~/atcoder/abc999/abc999_a
fetchsample                 # Downloadsの<問題名>.zip(無ければ最新のzip)を取り込み、展開まで自動実行
```

コンテスト全体を先にまとめて取得したい場合（全問題ページでSample DL済みの状態）:

```bash
cd ~/atcoder/abc999          # mkcontest で作ったコンテストルート
fetchcontest                 # abc999_a.zip 〜 abc999_g.zip を各問題フォルダへ振り分けて展開
```

zipを既に問題フォルダに手動で置いてある場合:

```bash
unzips                      # カレントの *.zip を展開
unzips --keep                # 展開後もzipを残す
unzips ./abc999_a.zip         # 特定のzipだけ指定
```

コンテストルートで一括展開（各問題フォルダに事前にzipを置いてある場合）:

```bash
cd ~/atcoder/abc999
unzips                      # abc999_*/*.zip をまとめて展開し、各問題フォルダのsamples/に振り分け
```
