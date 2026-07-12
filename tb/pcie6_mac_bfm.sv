//-----------------------------------------------------------------------------
// pcie6_mac_bfm.sv
//
// Minimal MAC/Controller bus-functional model for the PIPE 6.0 interface.
//
//   TX: on a start_tx pulse, sends burst_len parallel words per lane
//       (deterministic pattern, so the receiving side can self-check without
//       a shared scoreboard), then returns the lanes to electrical idle.
//   RX: on every rxdatavalid word, checks the data against the same pattern
//       sequence and counts errors.
//
// Common controls (reset_n, rate, powerdown, txdetectrx_loopback) are driven
// directly by the testbench, not by this BFM.
//-----------------------------------------------------------------------------
`timescale 1ps/1fs

module pcie6_mac_bfm
  import pcie6_phy_pkg::*;
#(
  parameter int    NUM_LANES = 1,
  parameter string NAME      = "MAC"
) (
  pcie6_pipe_if.mac pipe,

  input  logic        start_tx,     // one-cycle (or longer) request pulse
  input  int unsigned burst_len,    // words per lane for this burst
  output logic        tx_busy,

  output int unsigned tx_total,     // words sent (all lanes)
  output int unsigned rx_total,     // words received (all lanes)
  output int unsigned err_total     // data-compare errors
);

  // Deterministic payload: both link partners compute the same sequence,
  // indexed by (lane, word-count), so no scoreboard channel is needed.
  function automatic logic [PIPE_DATA_W-1:0] pattern(int unsigned lane,
                                                     int unsigned n);
    return (32'h9E37_79B9 * (n + 1)) ^ (32'h0F0F_A5A5 << lane) ^ lane;
  endfunction

  int unsigned tx_cnt [NUM_LANES];
  int unsigned rx_cnt [NUM_LANES];

  //--------------------------------------------------------------------------
  // TX driver
  //--------------------------------------------------------------------------
  initial begin
    tx_busy  = 1'b0;
    tx_total = 0;
    for (int l = 0; l < NUM_LANES; l++) begin
      tx_cnt[l]            = 0;
      pipe.txdata[l]       = '0;
      pipe.txdatavalid[l]  = 1'b0;
      pipe.txelecidle[l]   = 1'b1;
      pipe.rxstandby[l]    = 1'b0;
      pipe.m2p[l]          = 8'h00;
    end

    forever begin
      @(posedge pipe.pclk);
      if (start_tx && !tx_busy) begin
        tx_busy = 1'b1;
        for (int unsigned w = 0; w < burst_len; w++) begin
          for (int l = 0; l < NUM_LANES; l++) begin
            pipe.txelecidle[l]  = 1'b0;
            pipe.txdatavalid[l] = 1'b1;
            pipe.txdata[l]      = pattern(l, tx_cnt[l]);
            tx_cnt[l]++;
            tx_total++;
          end
          @(posedge pipe.pclk);
        end
        for (int l = 0; l < NUM_LANES; l++) begin
          pipe.txelecidle[l]  = 1'b1;
          pipe.txdatavalid[l] = 1'b0;
        end
        tx_busy = 1'b0;
      end
    end
  end

  //--------------------------------------------------------------------------
  // RX checker
  //--------------------------------------------------------------------------
  initial begin
    rx_total  = 0;
    err_total = 0;
    for (int l = 0; l < NUM_LANES; l++) rx_cnt[l] = 0;

    forever begin
      @(posedge pipe.pclk);
      for (int l = 0; l < NUM_LANES; l++) begin
        if (pipe.rxdatavalid[l]) begin
          logic [PIPE_DATA_W-1:0] exp;
          exp = pattern(l, rx_cnt[l]);
          if (pipe.rxdata[l] !== exp) begin
            err_total++;
            $display("[%0t] %s ERROR lane %0d word %0d: got 0x%08h expected 0x%08h",
                     $time, NAME, l, rx_cnt[l], pipe.rxdata[l], exp);
          end
          rx_cnt[l]++;
          rx_total++;
        end
      end
    end
  end

endmodule : pcie6_mac_bfm
