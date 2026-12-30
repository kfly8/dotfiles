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

- アーティファクトに、読む人に確認や判断をしてほしいことがあるときは、HTML に質問 1 件につき 1 つ `<meta name="confirm" content="質問">` を書く(Herdr の mod「Artifacts」が「要確認」として一覧に出す)
  - 回答をもらって解決した質問は、その `confirm` を `<meta name="confirmed" content="質問 → 決まったこと">` に置き換えて、公開し直す

- 確認用のサーバーを立てたら、報告に `- 何を確かめるページか: URL` の形で 1 件 1 行で書く(Herdr のサマリーに「確認できるページ」として出る)

- 出力を絞る道具は `~/.agents/bin/` にある(一覧は `agent-tools`、使い方は `<道具> --help`)。次の場面では先に使う: 長い TS/JS・Markdown を `cat`・`sed` で読む前に `outline`、何ファイルもある差分を `git diff` で読む前に `diff-brief`、多くのファイルに当たりそうな `rg` の代わりに `rg-brief`、CI のログは `ci-failures`、PR の状態は `pr-status`、CI 待ちは `pr-wait`(PR がなければ `ci-wait`)
  - 同じ読み方や加工を繰り返した、または出力が長すぎて要らない部分が多かったときは、道具を足す・直す案を、作業の報告の末尾に 1 行で書く

- Perl のコードを書く・直す・調べるとき、Perl・caravan・依存モジュールの版を上げるときは、先にスキル `perl-testing`(`~/.agents/skills/perl-testing/SKILL.md`)を読む。警告やエラーの原因の値は `Devel::Pinpoint`、性質のテストは `Test2::Tools::FastCheck`、テストの漏れは `Test2::Mutation`、版を上げたあとの依存モジュールは `caravan test-deps` で調べる
