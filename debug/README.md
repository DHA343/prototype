# 動作確認用の操作

F1で画面左上のキー一覧を開閉する。

## 敵の召喚

- Eキーを押すたびに、カーソル位置へ通常の敵を1体召喚する。長押しのキーリピートでは増やさない。
- `main/main.tscn` の `LowResolutionLayer/DebugSummon` が入力を受け取る。敵のシーン・生成先・登録通知は、参照するEnemySpawnerの設定を使う。定期生成の時計には触れない。
- 任意位置での確認用なので、通常スポーンの出現範囲・経路・重なりの事前検査は行わない。召喚後は通常の移動・戦闘・退場処理に従う。
- 無効化する場合はDebugSummonのProcess ModeをDisabledにする。
- 完全に削除する場合は、シーンのDebugSummonノードと `enemy_summon.gd` を削除する。

## 当たり判定の表示

- F2で通常表示 → 重ね表示 → 判定のみの順に切り替える。
- 判定のみでは盤面の背景も非表示にする。
- 盤面の壁・フリッパー・バンパーに加え、ボールと敵のBody、敵のHurtboxを表示する。敵のBodyとHurtboxが一致する場合は重ねて描画する。
- フリッパーの下端とその下の空きを確認するときは、画角を広げた [実験シーン](../experiments/collision_overlay/collision_overlay.tscn) を使う。
