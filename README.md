# PCIe 6.0 PHY 行为模型（SystemVerilog）

一个 **PCIe 6.0 物理层（PHY）仿真模型**：

- **上行（MAC 侧）**：PIPE 6.x 接口（SerDes 架构），以 SystemVerilog `interface` 实现
- **下行（线路侧）**：每 lane 一对差分串行线 `txp/txn`、`rxp/rxn`（`real` 类型归一化电压）
- 支持 **Gen1–Gen5 NRZ（2.5/5/8/16/32 GT/s）** 与 **Gen6 PAM4（64 GT/s，32 GBd，格雷映射 4 电平）**
- 仅面向仿真（行为级、不可综合），用 Verilator 即可跑通自校验 testbench

## 目录结构

```
rtl/
  pcie6_phy_pkg.sv    公共定义：速率/功耗编码、UI 时序、PAM4 格雷映射与切片器
  pcie6_pipe_if.sv    PIPE 6.0 interface（TxData/RxData、PhyStatus、RxStatus、
                      电气空闲、消息总线 M2P/P2M 等，含 mac/phy 两个 modport）
  pcie6_phy_lane.sv   单 lane SerDes：串化器 + 差分驱动、squelch 电气空闲检测、
                      UI 中心采样解串、跨到 PCLK 域输出
  pcie6_phy_top.sv    PHY 顶层：PCLK 生成（数据率/32）、复位/PowerDown/Rate 的
                      PhyStatus 握手、P1 态接收端检测（RxStatus=3'b011）、多 lane 例化
tb/
  pcie6_mac_bfm.sv    MAC/控制器 BFM：突发发送确定性数据，接收侧按同一序列自校验
  tb_pcie6_phy.sv     顶层 testbench：两个 PHY 通过差分线背靠背互连
Makefile              Verilator 构建/仿真/波形/lint 目标
```

## 模型要点

- **PIPE SerDes 架构**（PCIe 6.0 所采用）：扰码、FEC、128b/130b 与 1b/1b flit 编码
  均位于控制器侧，PHY 只透传原始比特，因此本模型的数据通路即“并行字 ↔ 线上符号”。
- **PAM4（Gen6）**：每 UI 承载 2 bit，按基础规范的格雷映射
  `00→-1V, 01→-1/3V, 11→+1/3V, 10→+1V`（归一化差分电压），接收端用三阈值切片还原。
- **电气空闲**：发送端把两条差分腿都驱到共模（Vdiff=0）；接收端以 |Vdiff| < 0.1
  作 squelch 检测并输出 `RxElecIdle`。
- **对齐简化**：串化器只在并行字边界启动/结束突发，接收端以“电气空闲退出”作为
  字对齐基准（代替真实 CDR + 块对齐），这也是“跑通仿真”所需的最小机制。
- 未建模内容：Tx 预加重/Rx 均衡、抖动/损耗信道、精度编码（precoding）、
  消息总线协议、真实 CDR。

## 运行仿真

依赖：Verilator ≥ 5.0（`apt install verilator`）、GNU Make、g++。

```bash
make sim      # 编译并运行，期望输出 *** TEST PASSED ***
make waves    # 同上并导出 tb_pcie6_phy.vcd 波形
make lint     # 仅做 Verilator lint
make clean
```

Testbench 流程：PIPE 复位 → P1 下接收端检测 → 进入 P0 →
依次在 Gen1…Gen6 六个速率下做双向突发传输（4 lane × 32 word/方向/速率），
接收侧对每个字自校验。参考输出：

```
[224000000] --- burst @ Gen1  2.5 GT/s NRZ ---
...
[1413950000] --- burst @ Gen6 64.0 GT/s PAM4 ---
[1434950000]     done: A rx=768 err=0 | B rx=768 err=0
TX words: A=768 B=768 | RX words: A=768 B=768 | errors: A=0 B=0
*** TEST PASSED ***
```
