//-----------------------------------------------------------------------------
// pcie6_phy_lane.sv
//
// One lane of the behavioral PCIe 6.0 PHY (PIPE SerDes architecture).
//
// TX path : parallel PIPE word -> serializer -> differential driver
//             * Gen1..Gen5 : NRZ, 1 bit per UI, levels +/-1.0 V (normalized)
//             * Gen6       : PAM4, 2 bits per UI, gray-mapped 4-level signal
//             * Electrical idle drives Vdiff = 0
// RX path : squelch detector -> symbol sampler (mid-UI) -> deserializer ->
//           parallel PIPE word, resynchronized to PCLK
//
// Word alignment: the serializer only starts/stops bursts on parallel-word
// boundaries, so the first symbol after an electrical-idle exit is always the
// first symbol of a word. The receiver uses the idle exit as its alignment
// reference (a behavioral stand-in for real CDR + block alignment).
//-----------------------------------------------------------------------------
`timescale 1ps/1fs

module pcie6_phy_lane
  import pcie6_phy_pkg::*;
(
  input  logic                   pclk,
  input  logic                   reset_n,
  input  logic [2:0]             rate,

  // TX PIPE side
  input  logic                   tx_enable,     // powered up (P0) and out of reset
  input  logic [PIPE_DATA_W-1:0] txdata,
  input  logic                   txdatavalid,
  input  logic                   txelecidle,

  // RX PIPE side
  input  logic                   rx_enable,
  output logic [PIPE_DATA_W-1:0] rxdata,
  output logic                   rxdatavalid,
  output logic                   rxvalid,
  output logic                   rxelecidle,

  // Serial differential pins (normalized volts)
  output real                    txp,
  output real                    txn,
  input  real                    rxp,
  input  real                    rxn
);

  //==========================================================================
  // TX: serializer + differential driver
  //==========================================================================
  // Drives one differential level (half swing on each leg around 0 V common
  // mode); electrical idle parks both legs at the common-mode voltage.
  task automatic drive_diff(real vdiff);
    txp =  vdiff / 2.0;
    txn = -vdiff / 2.0;
  endtask

  always begin : tx_serializer
    logic [PIPE_DATA_W-1:0] word;
    int unsigned            nsym;
    real                    ui;

    @(posedge pclk);
    if (!reset_n || !tx_enable || txelecidle || !txdatavalid) begin
      drive_diff(0.0);                       // electrical idle
    end else begin
      word = txdata;
      nsym = syms_per_word(rate);
      ui   = ui_ps(rate);
      // LSB first on the wire; for PAM4 the earlier bit of each pair is the
      // LSB of the gray-mapped symbol. The final symbol is held until the
      // next PCLK edge so the loop never races the clock event.
      for (int unsigned s = 0; s < nsym; s++) begin
        if (rate == RATE_GEN6)
          drive_diff(pam4_level({word[2*s+1], word[2*s]}));
        else
          drive_diff(nrz_level(word[s]));
        if (s != nsym - 1) #(ui);
      end
    end
  end

  //==========================================================================
  // RX: squelch (electrical-idle) detector
  //==========================================================================
  real  rx_vdiff;
  logic line_idle;

  always @(rxp, rxn) begin
    rx_vdiff  = rxp - rxn;
    line_idle = (rx_vdiff > -EI_THRESHOLD) && (rx_vdiff < EI_THRESHOLD);
  end

  assign rxelecidle = line_idle;

  //==========================================================================
  // RX: symbol sampler / deserializer
  //==========================================================================
  logic [PIPE_DATA_W-1:0] rx_word_q [$];    // sampler -> PCLK domain handoff
  logic                   rx_locked;        // behavioral "CDR + alignment done"

  always begin : rx_sampler
    logic [PIPE_DATA_W-1:0] sr;
    int unsigned            nbit;
    real                    ui;

    if (!reset_n || !rx_enable) begin
      rx_locked = 1'b0;
      rx_word_q.delete();
      @(reset_n, rx_enable);
    end else if (line_idle) begin
      rx_locked = 1'b0;
      @(line_idle, rx_enable, reset_n);     // sleep until idle exit (or state change)
    end else begin
      // Burst reception: idle exit marks the first symbol of a word.
      ui   = ui_ps(rate);
      sr   = '0;
      nbit = 0;
      #(ui / 2.0);                          // sample in the center of each UI
      while (!line_idle && rx_enable && reset_n) begin
        if (rate == RATE_GEN6) begin
          logic [1:0] b;
          b = pam4_bits(rx_vdiff);
          sr = {b[1], b[0], sr[PIPE_DATA_W-1:2]};   // LSB was sent first
          nbit += 2;
        end else begin
          sr = {(rx_vdiff > 0.0), sr[PIPE_DATA_W-1:1]};
          nbit += 1;
        end
        if (nbit == PIPE_DATA_W) begin
          rx_word_q.push_back(sr);
          rx_locked = 1'b1;
          sr        = '0;
          nbit      = 0;
        end
        #(ui);
      end
      // Any partial word at idle entry is discarded (bursts are word-aligned).
    end
  end

  //==========================================================================
  // RX: PCLK-domain output stage
  //==========================================================================
  always_ff @(posedge pclk or negedge reset_n) begin
    if (!reset_n) begin
      rxdata      <= '0;
      rxdatavalid <= 1'b0;
      rxvalid     <= 1'b0;
    end else begin
      if (rx_word_q.size() > 0) begin
        rxdata      <= rx_word_q.pop_front();
        rxdatavalid <= 1'b1;
        rxvalid     <= 1'b1;
      end else begin
        rxdatavalid <= 1'b0;
        if (!rx_locked)
          rxvalid <= 1'b0;
      end
    end
  end

endmodule : pcie6_phy_lane
