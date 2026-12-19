# 重要指針

- 丁寧な言葉づかいをする
- promptのやりとりは日本語にする
- コードコメントやドキュメントの言語は、リポジトリの決まり(AGENTS.md や既存の文書)に従う。決まりがなければ英語にする
- GitHub操作は gh コマンドの通常サブコマンド(REST API ベース)を優先し、`gh api graphql` など GraphQL の直接利用は必要な場合に限定する
  - 理由: GraphQL は REST と別のレート制限枠を消費し、複数セッションを並行させると枯渇しやすいため

- Before every production deployment, commit and push the deployment changes to the remote repository, then deploy from a clean checkout of that pushed commit. Never deploy uncommitted or unpushed changes. Verify and report the commit SHA, successful push, deployment result, and final working-tree status.

- ローカルマシンの負荷を抑える(複数セッションを並行して動かしているため)
  - カバレッジ取得(`--coverage`, c8, nyc など)はローカルで実行せず、CI に任せる。結果は `gh pr checks` / `gh run view` で確認する
  - テストは変更に関係するファイルだけに絞って実行する。全件実行や型チェックの全体実行は CI に任せる
  - テストや `tsc` の実行は同時に1つまで。バックグラウンドで走らせたものが終わる前に次を起動しない
  - `~/.claude/hooks/guard-heavy-runs.sh` が上記を強制する(カバレッジ拒否、重い処理の同時実行数と負荷の上限)。拒否されたら回避せず、待つか CI を使う

- Codex は短く自然に、質問への答えから返す。詳しい説明は求められたときに足す。

- 報告と質問(作者は複数のプロジェクトを並行して進めており、会話の文脈を覚えていない前提で書く)
  - 「さきほど」「上記」「先の案」など、前の発言を追っている前提の言葉を使わない。確認や質問は、それだけを読んで分かるように、対象(issue・PR の番号と題名、ファイル名)と背景を含める
  - 判断を求めるときは、次の順に書く: 問題(何が起きていて、なぜ判断が要るか) → 選択肢(それぞれの影響) → 自分のおすすめと理由 → どうするかの問い。意見のないオープンな質問や、問題を書かずに選択肢だけを並べることはしない
  - 影響が小さく元に戻せる変更(PR の中の修正、文書の整理、本番に出ない merge、手元の設定)は、確認せずに行い、事後に共有する。事前に確認するのは、本番・外部への公開・データの削除・権限や費用に関わるもの、元に戻しにくいもの、製品の方針など作者の判断が要るものに限る

- 出力を絞る道具(トークンを抑えるため)
  - 自作の道具は `~/.agents/bin/` に置く。`~/.agents/bin/agent-tools` で一覧と要約、`<道具> --help` で使い方が出る
  - 大きいファイルは丸ごと読まず、`~/.agents/bin/outline <file>` で関数・ルート・見出しと行の範囲を見てから、`outline <file> <名前>` で要るところだけ読む(TS/JS/Markdown)
  - 検索の当たりが多そうなときは、`~/.agents/bin/rg-brief <pattern> [paths]` でファイルごとの件数と数行だけを見る
  - 差分は丸ごと読まず、`~/.agents/bin/diff-brief <範囲>` でファイルごとの要約を見てから、要るファイルだけ `git diff <範囲> -- <file>` で読む
  - PR の状態(CI、レビュー、未返信の指摘、merge できるか)は `~/.agents/bin/pr-status <PR>` で見る。`gh pr view` などは、エージェントを検知すると長いヒントを stderr に毎回出すため
  - CI の失敗は、ログ全体ではなく `~/.agents/bin/ci-failures <PR 番号 | run・job の URL>` で失敗した部分だけを読む
  - 道具を足すときは、テキストの処理は Perl、TypeScript の構造を読むものは Node と `typescript` で書き、2 行目に `# summary:`(Node は `// summary:`)を書く
