//-----------------------------------------------------------------------------
// pcie6_phy_top.sv
//
// Behavioral PCIe 6.0 PHY, PIPE 6.x SerDes architecture.
//
//   MAC side  : pcie6_pipe_if (PIPE 6.0 parallel interface, PHY modport)
//   Line side : per-lane differential pairs txp/txn, rxp/rxn (normalized real
//               voltages; electrical idle = both legs at common mode)
//
// Implements, at simulation-model fidelity:
//   * PCLK generation (PCLK = data-rate / 32, e.g. 2 GHz at 64 GT/s)
//   * PhyStatus handshakes for reset, PowerDown changes and Rate changes
//   * Receiver detection in P1 via TxDetectRx_Loopback (always reports a
//     receiver present, RxStatus = 3'b011)
//   * Per-lane serializer/deserializer: NRZ for Gen1-5, gray-coded PAM4 for
//     Gen6 (64 GT/s), with squelch-based electrical-idle detection
//-----------------------------------------------------------------------------
`timescale 1ps/1fs

module pcie6_phy_top
  import pcie6_phy_pkg::*;
#(
  parameter int NUM_LANES = 1
) (
  pcie6_pipe_if.phy pipe,

  // Serial differential pins
  output real       txp [NUM_LANES],
  output real       txn [NUM_LANES],
  input  real       rxp [NUM_LANES],
  input  real       rxn [NUM_LANES]
);

  // PhyStatus pulse duration handshakes take, in PCLK cycles.
  localparam int RXDETECT_CYCLES = 8;

  //==========================================================================
  // PCLK generation: one PCLK period carries one PIPE_DATA_W-bit word.
  //   period = syms_per_word(rate) * ui_ps(rate)
  //   Gen1: 78.125 MHz ... Gen5: 1 GHz ... Gen6: 2 GHz
  //==========================================================================
  logic pclk_int = 1'b0;

  always begin : pclk_gen
    real half_period;
    half_period = syms_per_word(pipe.rate) * ui_ps(pipe.rate) / 2.0;
    #(half_period) pclk_int = ~pclk_int;
  end

  assign pipe.pclk = pclk_int;

  //==========================================================================
  // Control: reset / PowerDown / Rate / RxDetect handshakes on PhyStatus
  //==========================================================================
  logic       phystatus_int;
  logic       phy_ready;          // out of reset, current rate/power applied
  logic [2:0] rxstatus_com;       // broadcast to all lanes by this model

  task automatic phystatus_pulse(int cycles);
    phystatus_int = 1'b1;
    repeat (cycles) @(posedge pclk_int);
    phystatus_int = 1'b0;
  endtask

  always begin : ctrl_fsm
    logic [2:0] cur_rate;
    logic [1:0] cur_pd;

    // --- Reset: PhyStatus held high, drops when the PHY is ready ---
    phystatus_int = 1'b1;
    phy_ready     = 1'b0;
    rxstatus_com  = RXSTATUS_NONE;
    @(posedge pipe.reset_n);
    repeat (4) @(posedge pclk_int);          // "PLL lock" time
    cur_rate      = pipe.rate;
    cur_pd        = pipe.powerdown;
    phystatus_int = 1'b0;
    phy_ready     = 1'b1;

    // --- Operational: watch for control changes until the next reset ---
    while (pipe.reset_n) begin
      @(posedge pclk_int);
      if (!pipe.reset_n) break;

      if (pipe.rate != cur_rate) begin
        // Rate change: retime PCLK, then signal completion with PhyStatus.
        phy_ready = 1'b0;
        cur_rate  = pipe.rate;
        repeat (4) @(posedge pclk_int);      // rate-switch settling time
        phy_ready = 1'b1;
        phystatus_pulse(1);
      end
      else if (pipe.powerdown != cur_pd) begin
        cur_pd = pipe.powerdown;
        phystatus_pulse(1);                  // power-state change accepted
      end
      else if (pipe.txdetectrx_loopback && pipe.powerdown == PD_P1) begin
        // Receiver detection: this model always finds a receiver.
        repeat (RXDETECT_CYCLES) @(posedge pclk_int);
        rxstatus_com = RXSTATUS_RX_DETECTED;
        phystatus_pulse(1);
        @(posedge pclk_int);      // hold RxStatus through the PhyStatus pulse
        rxstatus_com = RXSTATUS_NONE;
        wait (!pipe.txdetectrx_loopback);   // level wait: no edge can be missed
      end
    end
  end

  assign pipe.phystatus = phystatus_int;

  //==========================================================================
  // Per-lane SerDes
  //==========================================================================
  logic lane_active;
  assign lane_active = phy_ready && (pipe.powerdown == PD_P0);

  for (genvar l = 0; l < NUM_LANES; l++) begin : g_lane

    pcie6_phy_lane u_lane (
      .pclk        (pclk_int),
      .reset_n     (pipe.reset_n),
      .rate        (pipe.rate),

      .tx_enable   (lane_active),
      .txdata      (pipe.txdata[l]),
      .txdatavalid (pipe.txdatavalid[l]),
      .txelecidle  (pipe.txelecidle[l]),

      .rx_enable   (lane_active && !pipe.rxstandby[l]),
      .rxdata      (pipe.rxdata[l]),
      .rxdatavalid (pipe.rxdatavalid[l]),
      .rxvalid     (pipe.rxvalid[l]),
      .rxelecidle  (pipe.rxelecidle[l]),

      .txp         (txp[l]),
      .txn         (txn[l]),
      .rxp         (rxp[l]),
      .rxn         (rxn[l])
    );

    assign pipe.rxstatus[l]        = rxstatus_com;
    assign pipe.rxstandbystatus[l] = pipe.rxstandby[l];
    assign pipe.p2m[l]             = 8'h00;   // message bus not modeled
  end

endmodule : pcie6_phy_top
