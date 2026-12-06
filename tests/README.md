# CLI テスト

Autoload の初期化後にテストを読み込むため、`tests/run.gd` にテストスクリプトのパスを渡す。

```powershell
godot --headless --path . --script res://tests/run.gd -- res://combat/tests/combat_test.gd
```

`pinball/tests/render_test.gd` は画面を描画するため、`--headless` を外して実行する。
