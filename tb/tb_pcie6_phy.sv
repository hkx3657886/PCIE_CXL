//-----------------------------------------------------------------------------
// tb_pcie6_phy.sv
//
// Testbench: two behavioral PCIe 6.0 PHYs connected back-to-back through
// their differential serial pins (zero-delay, lossless "channel").
//
//   MAC BFM A <--PIPE 6.0--> PHY A <==diff pairs==> PHY B <--PIPE 6.0--> MAC BFM B
//
// Sequence:
//   1. PIPE reset with PowerDown = P1, wait for PhyStatus deassertion
//   2. Receiver detection (TxDetectRx in P1, expect RxStatus = 3'b011)
//   3. Enter P0
//   4. For each rate Gen1 (2.5 GT/s NRZ) ... Gen6 (64 GT/s PAM4):
//        - request the rate change, wait for the PhyStatus completion pulse
//        - send a data burst in both directions simultaneously
//        - wait for all words to arrive and self-check against the pattern
//   5. Report PASS/FAIL
//-----------------------------------------------------------------------------
`timescale 1ps/1fs

module tb_pcie6_phy;

  import pcie6_phy_pkg::*;

  localparam int          NUM_LANES = 4;
  localparam int unsigned BURST_LEN = 32;              // words per lane per burst
  localparam real         TIMEOUT_PS = 50_000_000.0;   // 50 us global watchdog

  //--------------------------------------------------------------------------
  // PIPE interfaces and serial channel
  //--------------------------------------------------------------------------
  pcie6_pipe_if #(.NUM_LANES(NUM_LANES)) pipe_a ();
  pcie6_pipe_if #(.NUM_LANES(NUM_LANES)) pipe_b ();

  real a2b_p [NUM_LANES];   // PHY A tx -> PHY B rx
  real a2b_n [NUM_LANES];
  real b2a_p [NUM_LANES];   // PHY B tx -> PHY A rx
  real b2a_n [NUM_LANES];

  pcie6_phy_top #(.NUM_LANES(NUM_LANES)) phy_a (
    .pipe (pipe_a),
    .txp  (a2b_p), .txn (a2b_n),
    .rxp  (b2a_p), .rxn (b2a_n)
  );

  pcie6_phy_top #(.NUM_LANES(NUM_LANES)) phy_b (
    .pipe (pipe_b),
    .txp  (b2a_p), .txn (b2a_n),
    .rxp  (a2b_p), .rxn (a2b_n)
  );

  //--------------------------------------------------------------------------
  // MAC BFMs
  //--------------------------------------------------------------------------
  logic        start_a, start_b;
  logic        busy_a,  busy_b;
  int unsigned txw_a, rxw_a, err_a;
  int unsigned txw_b, rxw_b, err_b;

  pcie6_mac_bfm #(.NUM_LANES(NUM_LANES), .NAME("MAC-A")) mac_a (
    .pipe (pipe_a), .start_tx (start_a), .burst_len (BURST_LEN),
    .tx_busy (busy_a), .tx_total (txw_a), .rx_total (rxw_a), .err_total (err_a)
  );

  pcie6_mac_bfm #(.NUM_LANES(NUM_LANES), .NAME("MAC-B")) mac_b (
    .pipe (pipe_b), .start_tx (start_b), .burst_len (BURST_LEN),
    .tx_busy (busy_b), .tx_total (txw_b), .rx_total (rxw_b), .err_total (err_b)
  );

  //--------------------------------------------------------------------------
  // Helpers
  //--------------------------------------------------------------------------
  function automatic string rate_name(logic [2:0] r);
    case (r)
      RATE_GEN1: return "Gen1  2.5 GT/s NRZ";
      RATE_GEN2: return "Gen2  5.0 GT/s NRZ";
      RATE_GEN3: return "Gen3  8.0 GT/s NRZ";
      RATE_GEN4: return "Gen4 16.0 GT/s NRZ";
      RATE_GEN5: return "Gen5 32.0 GT/s NRZ";
      default:   return "Gen6 64.0 GT/s PAM4";
    endcase
  endfunction

  // Wait for a full PhyStatus pulse on both PHYs.
  task automatic wait_phystatus_pulse;
    fork
      begin @(posedge pipe_a.phystatus); @(negedge pipe_a.phystatus); end
      begin @(posedge pipe_b.phystatus); @(negedge pipe_b.phystatus); end
    join
  endtask

  // Run one bidirectional burst at the current rate and wait for completion.
  task automatic run_burst(logic [2:0] r);
    int unsigned exp_rx_a, exp_rx_b;
    exp_rx_a = rxw_a + BURST_LEN * NUM_LANES;
    exp_rx_b = rxw_b + BURST_LEN * NUM_LANES;

    $display("[%0t] --- burst @ %s ---", $time, rate_name(r));
    start_a = 1'b1;
    start_b = 1'b1;
    @(posedge pipe_a.pclk);
    @(posedge pipe_b.pclk);
    start_a = 1'b0;
    start_b = 1'b0;

    wait (rxw_a == exp_rx_a && rxw_b == exp_rx_b && !busy_a && !busy_b);
    repeat (8) @(posedge pipe_a.pclk);   // drain back to electrical idle
    $display("[%0t]     done: A rx=%0d err=%0d | B rx=%0d err=%0d",
             $time, rxw_a, err_a, rxw_b, err_b);
  endtask

  //--------------------------------------------------------------------------
  // Main stimulus
  //--------------------------------------------------------------------------
  logic [2:0] rates [6] = '{RATE_GEN1, RATE_GEN2, RATE_GEN3,
                            RATE_GEN4, RATE_GEN5, RATE_GEN6};

  initial begin : main
    start_a = 1'b0;
    start_b = 1'b0;

    // 1) PIPE reset, PowerDown = P1, rate = Gen1
    pipe_a.reset_n = 1'b0;  pipe_b.reset_n = 1'b0;
    pipe_a.rate = RATE_GEN1;  pipe_b.rate = RATE_GEN1;
    pipe_a.powerdown = PD_P1;  pipe_b.powerdown = PD_P1;
    pipe_a.txdetectrx_loopback = 1'b0;  pipe_b.txdetectrx_loopback = 1'b0;
    #10_000;   // 10 ns
    pipe_a.reset_n = 1'b1;  pipe_b.reset_n = 1'b1;
    fork
      @(negedge pipe_a.phystatus);
      @(negedge pipe_b.phystatus);
    join
    $display("[%0t] PIPE reset complete (PhyStatus deasserted)", $time);

    // 2) Receiver detection in P1
    pipe_a.txdetectrx_loopback = 1'b1;
    pipe_b.txdetectrx_loopback = 1'b1;
    wait_phystatus_pulse();
    if (pipe_a.rxstatus[0] !== RXSTATUS_RX_DETECTED ||
        pipe_b.rxstatus[0] !== RXSTATUS_RX_DETECTED)
      $fatal(1, "receiver detection failed");
    pipe_a.txdetectrx_loopback = 1'b0;
    pipe_b.txdetectrx_loopback = 1'b0;
    $display("[%0t] receiver detected on both link partners", $time);

    // 3) Enter P0
    pipe_a.powerdown = PD_P0;
    pipe_b.powerdown = PD_P0;
    wait_phystatus_pulse();
    $display("[%0t] entered P0", $time);

    // 4) Bursts across every supported rate
    foreach (rates[i]) begin
      if (rates[i] != pipe_a.rate) begin
        pipe_a.rate = rates[i];
        pipe_b.rate = rates[i];
        wait_phystatus_pulse();
        $display("[%0t] rate change to %s complete", $time, rate_name(rates[i]));
      end
      run_burst(rates[i]);
    end

    // 5) Final report
    $display("--------------------------------------------------------------");
    $display("TX words: A=%0d B=%0d | RX words: A=%0d B=%0d | errors: A=%0d B=%0d",
             txw_a, txw_b, rxw_a, rxw_b, err_a, err_b);
    if (err_a == 0 && err_b == 0 &&
        rxw_a == txw_b && rxw_b == txw_a && rxw_a != 0)
      $display("*** TEST PASSED ***");
    else
      $display("*** TEST FAILED ***");
    $finish;
  end

  // Global watchdog
  initial begin
    #(TIMEOUT_PS);
    $display("*** TEST FAILED: global timeout ***");
    $fatal(1);
  end

  // Optional waveform dump: +trace
  initial begin
    if ($test$plusargs("trace")) begin
      $dumpfile("tb_pcie6_phy.vcd");
      $dumpvars(0, tb_pcie6_phy);
    end
  end

endmodule : tb_pcie6_phy
