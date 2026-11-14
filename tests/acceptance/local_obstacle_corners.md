# 单人邻近回接与原请求续发

- `LOCAL-REJOIN-RESUME-REQUEST` 从合法的已到达侧移停点开始。原路线接点位于邻近回接范围外，下一步把原目的地和序号交给普通路线队列。核对真实位置、后续实际到达、受保护的静止人物、每步扫掠安全、原请求只续发一次，以及停点的保存恢复。保存校验拒绝独立的多转角状态。
- `LOCAL-REJOIN-RESUME-LANDING` 从跨层行程接近候梯区前的合法侧移停点开始。原移动请求续行，到本层队尾后实际排队、登梯并走到原目的地，全程保留请求序。
- `LOCAL-FIXED-REGIONS` 验证紧邻出口会检查当前固定身体。身体离开后出口恢复通行。查询保持世界事实，缺少实际区域的身体不能视为通路已清空。

```powershell
godot --headless --path . --script res://tests/acceptance/local_obstacle_corners_runner.gd -- <output.json> LOCAL-REJOIN-RESUME-REQUEST LOCAL-REJOIN-RESUME-LANDING LOCAL-FIXED-REGIONS
```
