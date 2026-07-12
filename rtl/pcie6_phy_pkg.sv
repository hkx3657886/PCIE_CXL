//-----------------------------------------------------------------------------
// pcie6_phy_pkg.sv
//
// Common definitions for the behavioral PCIe 6.0 PHY model:
//   * PIPE rate / power-state encodings
//   * Per-rate UI (unit interval) timing
//   * PAM4 gray mapping <-> differential voltage levels (Gen6 only)
//
// Simulation-only model: voltages are normalized (full swing = +/-1.0 V
// differential), timing uses a 1 ps time unit with 1 fs precision.
//-----------------------------------------------------------------------------
`timescale 1ps/1fs

package pcie6_phy_pkg;

  // Parallel data width per lane on the PIPE interface (SerDes architecture).
  localparam int PIPE_DATA_W = 32;

  // PIPE Rate[2:0] encoding.
  typedef enum logic [2:0] {
    RATE_GEN1 = 3'd0,  //  2.5 GT/s NRZ
    RATE_GEN2 = 3'd1,  //  5.0 GT/s NRZ
    RATE_GEN3 = 3'd2,  //  8.0 GT/s NRZ
    RATE_GEN4 = 3'd3,  // 16.0 GT/s NRZ
    RATE_GEN5 = 3'd4,  // 32.0 GT/s NRZ
    RATE_GEN6 = 3'd5   // 64.0 GT/s PAM4 (32 GBd, 2 bits per UI)
  } rate_e;

  // PIPE PowerDown[1:0] encoding.
  typedef enum logic [1:0] {
    PD_P0  = 2'b00,    // Normal operation
    PD_P0S = 2'b01,    // Low recovery-time latency power state
    PD_P1  = 2'b10,    // Longer recovery-time latency (rx-detect allowed here)
    PD_P2  = 2'b11    // Lowest power state
  } powerdown_e;

  // RxStatus[2:0] encodings (subset used by this model).
  localparam logic [2:0] RXSTATUS_NONE        = 3'b000;
  localparam logic [2:0] RXSTATUS_RX_DETECTED = 3'b011;

  // Unit interval (one line symbol) in picoseconds for each rate.
  // Note: Gen6 runs at the same 32 GBd symbol rate as Gen5 but carries
  // 2 bits per UI using PAM4, doubling the data rate to 64 GT/s.
  function automatic real ui_ps(logic [2:0] rate);
    case (rate)
      RATE_GEN1: return 400.0;
      RATE_GEN2: return 200.0;
      RATE_GEN3: return 125.0;
      RATE_GEN4: return 62.5;
      RATE_GEN5: return 31.25;
      default:   return 31.25;  // RATE_GEN6
    endcase
  endfunction

  function automatic int unsigned bits_per_ui(logic [2:0] rate);
    return (rate == RATE_GEN6) ? 2 : 1;
  endfunction

  // Number of line symbols needed to carry one PIPE parallel word.
  function automatic int unsigned syms_per_word(logic [2:0] rate);
    return PIPE_DATA_W / bits_per_ui(rate);
  endfunction

  //---------------------------------------------------------------------------
  // PAM4 gray mapping (PCIe 6.0, Base Spec chapter 8):
  //   bits {MSB,LSB} : 00 -> level 0, 01 -> level 1, 11 -> level 2, 10 -> level 3
  // Normalized differential voltages for the four levels.
  //---------------------------------------------------------------------------
  function automatic real pam4_level(logic [1:0] b);
    case (b)
      2'b00:   return -1.0;
      2'b01:   return -1.0 / 3.0;
      2'b11:   return  1.0 / 3.0;
      default: return  1.0;       // 2'b10
    endcase
  endfunction

  // PAM4 slicer: differential voltage -> gray-decoded bit pair {MSB,LSB}.
  function automatic logic [1:0] pam4_bits(real vdiff);
    if      (vdiff < -2.0 / 3.0) return 2'b00;
    else if (vdiff <  0.0)       return 2'b01;
    else if (vdiff <  2.0 / 3.0) return 2'b11;
    else                         return 2'b10;
  endfunction

  // NRZ levels.
  function automatic real nrz_level(logic b);
    return b ? 1.0 : -1.0;
  endfunction

  // Squelch / electrical-idle detection threshold on |Vdiff| (normalized).
  localparam real EI_THRESHOLD = 0.10;

endpackage : pcie6_phy_pkg
