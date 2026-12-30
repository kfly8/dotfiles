---
name: perl-testing
description: Perl のコードを書く・直す・テストする・調べるときに使う。警告やエラーの原因の値を Devel::Pinpoint で指し、性質のテスト(property based testing、PBT)を Test2::Tools::FastCheck で書き、テストの漏れを Test2::Mutation(mutation testing)で探す。版を上げたあとの依存モジュールを caravan test-deps で確かめる。`.pm`・`.pl`・`.t` を変更するとき、`Use of uninitialized value` や `Can't call method "x" on an undefined value` の原因を調べるとき、Perl のテストを足す・見直すとき、Perl・caravan・依存モジュールの版を上げるときに読む。
---

# perl-testing

| 知りたいこと | 道具 |
|---|---|
| 警告やエラーの原因は、その行のどの値か | `Devel::Pinpoint` |
| 思いつかなかった入力でも正しいか | `Test2::Tools::FastCheck` |
| テストは、コードの間違いに気づけるか | `Test2::Mutation` |
| 版を上げても、依存モジュールは動くか | `caravan test-deps` |

## 前提

- 動かす perl は 5.38 以降(FastCheck だけなら 5.36)。対象のコードは古い版向けでもよい。
- 入っていない道具は `cpanm Devel::Pinpoint Test2::Mutation Test2::Tools::FastCheck` で入れる。使い方の詳細は `perldoc <モジュール>` で読む。
- `Devel::Pinpoint` と `Test2::Mutation` は手元の道具なので、`cpanfile` にもコードにも書かない。
- FastCheck を使うテストは `t/property.t` に分ける。CPAN モジュールでは、先頭に `use Test2::Require::Module 'Test2::Tools::FastCheck';` を書いて、入っていない環境では飛ばす(`cpanfile` の `on test` には、FastCheck ではなく `Test2::Suite` を書く)。アプリでは `cpanfile` の `on test` に足し、この行は書かない。

## 警告・エラーの原因を調べる: Devel::Pinpoint

警告やエラーが出ているときに使う。何も出ずに結果だけが違う不具合には効かない。

`print` や `Data::Dumper` を足す前に、同じコマンドに `-MDevel::Pinpoint` を付けて動かす。原因の値の下に印と中身が出る。

```sh
perl -Ilib -MDevel::Pinpoint app.pl
PERL5OPT=-MDevel::Pinpoint prove -l t/order.t
```

```
Use of uninitialized value in concatenation (.) or string at app.pl line 4.
  4 | print "Hello $user->{name}, your plan is $user->{plan}.\n";
    |                                          ^^^^^^^^^^^^^ undef
```

- 印は「どの値か」までしか教えない。直すのは、その値がそうなった場所。`// ''` や `no warnings` で隠して終わりにしない。仕様として欠けてよい値なら、`//` で既定値を入れてよい。
- 直したら、警告が出ないこともテストにする: `ok no_warnings { total($items, $member) }, 'no warnings';`(Test2::V0)
- 印が付かないメッセージもある。そのときは普段どおり調べる。
- `$@` にも印が入るので、`$@` の全体を比べるテストは落ちる。調べるときだけ使い、CI の設定には入れない。

## 性質でテストする: Test2::Tools::FastCheck

入力の範囲が広い関数(変換、解析、計算、並べ替え、集計)に、例のテストに加えて書く。入力が数通りしかないものや、外部とのやり取りだけのコードには書かない。

性質の見つけ方:

- 往復で戻る: `decode(encode($x))` が `$x` になる
- 2 回しても同じ: `normalize(normalize($x))` が `normalize($x)` になる
- 変わらないものがある: 並べ替えの前後で件数と要素が同じ、合計が同じ
- 単純で遅い実装と同じ結果になる
- どんな入力でも例外にならない、結果が決まった範囲に収まる

```perl
use v5.36;
use Test2::V0;
use Test2::Tools::FastCheck;

property 'decode is the reverse of encode' => [ fc->array(fc->string) ], sub ($names) {
    is decode(encode($names)), $names;
};

done_testing;
```

- 実装と同じ計算をテストに書かない。同じ間違いをしても通ってしまう。
- 欠けることがある値は `fc->option(fc->nat)` で `undef` を混ぜる。ほかの値の作り方は `perldoc Test2::Tools::FastCheck` の ARBITRARIES にある。
- 受け取った配列やハッシュは書き換えない。書き換えるならコピーする。
- 失敗したら `Counterexample` を読み、コードと性質のどちらが間違いかを決める。通すためだけに入力の範囲を狭めない。
- 再現には、表示された `seed` と `path` を `property` に渡す。直したら消し、見つかった入力を `examples => [ [ ... ] ]` で残す。

## テストの漏れを探す: Test2::Mutation

コードを少しずつ間違えさせて、テストが落ちるかを見る。全体では時間がかかるので、絞って動かす。コードを変えたら、変えた行だけ。テストだけを変えたら、差分ではなく、そのテストが確かめるモジュールを指定する(テストの差分からは変異が作られず、何も試さずに終了コード 0 になる)。

```sh
# 変えた行だけ。まだ add していない新しい .pm は差分に出ないので、先に git add -N lib/Price.pm
git diff --merge-base main | test2-mutation --in-diff - -t t/price.t

# 1 つのモジュールだけ
test2-mutation lib/Price.pm -t t/price.t
```

リポジトリの一番上で動かす。途中のディレクトリーで動かすなら `git diff --relative` にする。`-t` は何度でも書ける。変えたコードを通るテストを全部渡す。`git add -N` したファイルは、commit しないなら最後に `git restore --staged lib/Price.pm` で戻す。XS のモジュールでは、ビルドしてから `-b` を付ける。

**変異したコードは実際に動く。** ファイルを消す、外部に送る、本番の DB に触るコードには使わない。

`survived` は、間違えてもどのテストも落ちなかったところ。1 つずつ、次のどれかにする。

1. テストを足す。多くは境界の値(`>=` ならちょうどその値)が抜けている。
2. その条件が要らないコードなら、消す。
3. 動きが元と同じになる変異なら、そのままにする。

`timeout` は、見つけられた変異に数える。なくすためにコードを書き換えない。`not reached` は、テストが通っていない行。score を 100% にすることは目的にしない。終了コード 1 は、残った変異があるか、指定したモジュールをどのテストも読み込んでいないという意味で、道具の失敗ではない。変異が 0 個なら、何も確かめられていない。

## 版を上げたあとに確かめる: caravan test-deps

`caravan install` は、依存モジュールのテストをせずに入れる。`caravan test-deps` は、そのテストを `cpanfile.snapshot` の版の組み合わせで、いまの Perl と環境で動かす。

使うのは次のとき。自分のコードの不具合は見つからないので、PR のたびには動かさず、CI にも入れない。

- Perl の版を上げた
- `caravan update` で依存モジュールの版を上げた
- OS や CPU が変わった
- caravan 自体を上げた(caravan の問題を早く見つけるため)

`cpanfile` のある場所で、この順に動かす。

```sh
caravan install
caravan test-deps -j 1                 # 特定のモジュールだけなら、最後に名前を書く
caravan exec -- prove -l t/order.t     # 自分のテスト。関係するものだけ動かし、全件は CI に任せる
caravan audit                          # 既知の脆弱性
```

- `-j` を付けないと、CPU の数だけ同時に動く。手元では `-j 1` にする。
- 失敗したら、表示されたログを読み、上げる前の版でも失敗するかを比べる。もとから失敗するものは、今回の原因ではない。
- caravan の問題に見えたら、再現する手順をまとめて作者に伝える。本家への投稿は、作者の了承を得てから。
- 作者が手元で使う `cv` は `caravan` の alias で、エージェントやスクリプトからは使えない。

## 進め方

1. 警告やエラーが出ていれば、Pinpoint で原因の値を見つける。不具合は、落ちるテストを書いてから直す。
2. 入力の範囲が広ければ、性質のテストを足す。
3. 変えた行に Test2::Mutation をかけ、`survived` を片付ける。
4. 報告には、見つけた原因、足したテスト、残した変異とその理由を書く。
