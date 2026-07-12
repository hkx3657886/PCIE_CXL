//-----------------------------------------------------------------------------
// pcie6_pipe_if.sv
//
// PIPE 6.x interface (SerDes architecture) between the MAC/Controller and the
// PHY, per lane. This model implements the key operational signal set:
//
//   MAC -> PHY : TxData, TxDataValid, TxElecIdle, TxDetectRx_Loopback,
//                PowerDown, Rate, RxStandby, M2P message bus
//   PHY -> MAC : PCLK, RxData, RxDataValid, RxValid, RxElecIdle, RxStatus,
//                PhyStatus, RxStandbyStatus, P2M message bus
//
// In the PIPE SerDes architecture (used for PCIe 6.0) the PHY contains only
// the electrical/serialization layer; scrambling, FEC, 8b/10b, 128b/130b and
// 1b/1b flit encoding all live in the controller, so the PHY moves raw bits.
//-----------------------------------------------------------------------------
`timescale 1ps/1fs

interface pcie6_pipe_if
  import pcie6_phy_pkg::*;
#(
  parameter int NUM_LANES = 1
);

  //--------------------------------------------------------------------------
  // Clock / reset / control (common)
  //--------------------------------------------------------------------------
  logic                   pclk;        // PHY -> MAC: parallel data clock
  logic                   reset_n;     // MAC -> PHY: active-low PIPE reset
  logic [2:0]             rate;        // MAC -> PHY: link rate (rate_e)
  logic [1:0]             powerdown;   // MAC -> PHY: power state (powerdown_e)
  logic                   phystatus;   // PHY -> MAC: handshake / completion

  //--------------------------------------------------------------------------
  // Transmit (MAC -> PHY), per lane
  //--------------------------------------------------------------------------
  logic [PIPE_DATA_W-1:0] txdata          [NUM_LANES];
  logic                   txdatavalid     [NUM_LANES];
  logic                   txelecidle      [NUM_LANES];
  logic                   txdetectrx_loopback;         // receiver detect / loopback request

  //--------------------------------------------------------------------------
  // Receive (PHY -> MAC), per lane
  //--------------------------------------------------------------------------
  logic [PIPE_DATA_W-1:0] rxdata          [NUM_LANES];
  logic                   rxdatavalid     [NUM_LANES];
  logic                   rxvalid         [NUM_LANES];  // symbol lock & valid data
  logic                   rxelecidle      [NUM_LANES];  // async electrical idle detect
  logic [2:0]             rxstatus        [NUM_LANES];
  logic                   rxstandby       [NUM_LANES];  // MAC -> PHY
  logic                   rxstandbystatus [NUM_LANES];  // PHY -> MAC

  //--------------------------------------------------------------------------
  // PIPE low pin-count message bus (8-bit, per lane). Carried but not
  // interpreted by this behavioral model.
  //--------------------------------------------------------------------------
  logic [7:0]             m2p             [NUM_LANES];  // MAC -> PHY
  logic [7:0]             p2m             [NUM_LANES];  // PHY -> MAC

  //--------------------------------------------------------------------------
  // Modports
  //--------------------------------------------------------------------------
  modport phy (
    output pclk, phystatus,
    input  reset_n, rate, powerdown,
    input  txdata, txdatavalid, txelecidle, txdetectrx_loopback,
    output rxdata, rxdatavalid, rxvalid, rxelecidle, rxstatus, rxstandbystatus,
    input  rxstandby,
    input  m2p,
    output p2m
  );

  modport mac (
    input  pclk, phystatus,
    output reset_n, rate, powerdown,
    output txdata, txdatavalid, txelecidle, txdetectrx_loopback,
    input  rxdata, rxdatavalid, rxvalid, rxelecidle, rxstatus, rxstandbystatus,
    output rxstandby,
    output m2p,
    input  p2m
  );

endinterface : pcie6_pipe_if
