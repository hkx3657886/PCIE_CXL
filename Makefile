# Behavioral PCIe 6.0 PHY model - simulation makefile (Verilator >= 5.0)

VERILATOR ?= verilator
TOP       := tb_pcie6_phy

RTL := rtl/pcie6_phy_pkg.sv \
       rtl/pcie6_pipe_if.sv \
       rtl/pcie6_phy_lane.sv \
       rtl/pcie6_phy_top.sv

TB  := tb/pcie6_mac_bfm.sv \
       tb/tb_pcie6_phy.sv

# BLKSEQ / UNUSEDSIGNAL are expected in a behavioral (non-synthesizable)
# model: delay-based processes intentionally use blocking assignments, and
# some PIPE signals are carried for completeness without being consumed.
VFLAGS := --binary --timing -sv --top-module $(TOP) \
          --trace --trace-structs \
          -Wall -Wno-fatal -Wno-BLKSEQ -Wno-UNUSEDSIGNAL \
          -j 0

.PHONY: all sim lint waves clean

all: sim

obj_dir/V$(TOP): $(RTL) $(TB) Makefile
	$(VERILATOR) $(VFLAGS) $(RTL) $(TB)

sim: obj_dir/V$(TOP)
	obj_dir/V$(TOP)

# Run with VCD waveform dump (writes tb_pcie6_phy.vcd)
waves: obj_dir/V$(TOP)
	obj_dir/V$(TOP) +trace

lint:
	$(VERILATOR) --lint-only --timing -sv --top-module $(TOP) \
	  -Wall -Wno-BLKSEQ -Wno-UNUSEDSIGNAL $(RTL) $(TB)

clean:
	rm -rf obj_dir *.vcd
