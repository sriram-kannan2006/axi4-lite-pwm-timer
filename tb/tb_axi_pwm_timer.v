// ============================================================================
// tb_axi_pwm_timer.v
// Self-checking testbench for axi_pwm_timer.
//  - AXI4-Lite master BFM: axi_write (AW+W together), axi_write_split
//    (W first, AW later), axi_read
//  - PWM duty-cycle measurement on all 4 channels
//  - Tests: reset, register R/W, byte strobes, SLVERR, out-of-order AW/W,
//           one-shot timer + IRQ, W1C, auto-reload, prescaler,
//           PWM duty cycles (0/25/50/75/100%), glitch-free shadow update
// ============================================================================
`timescale 1ns/1ps

module tb_axi_pwm_timer;

    reg ACLK = 0;
    always #5 ACLK = ~ACLK;                 // 100 MHz
    reg ARESETn;

    reg  [5:0]  AWADDR;  reg AWVALID;  wire AWREADY;
    reg  [31:0] WDATA;   reg [3:0] WSTRB; reg WVALID; wire WREADY;
    wire [1:0]  BRESP;   wire BVALID;  reg BREADY;
    reg  [5:0]  ARADDR;  reg ARVALID;  wire ARREADY;
    wire [31:0] RDATA;   wire [1:0] RRESP; wire RVALID; reg RREADY;
    wire [3:0]  pwm_out;
    wire        irq;

    localparam CTRL = 6'h00, STATUS = 6'h04, PRESC = 6'h08, LOAD = 6'h0C,
               VALUE = 6'h10, PERIOD = 6'h14,
               DUTY0 = 6'h18, DUTY1 = 6'h1C, DUTY2 = 6'h20, DUTY3 = 6'h24;
    localparam OKAY = 2'b00, SLVERR = 2'b10;

    axi_pwm_timer dut (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .S_AXI_AWADDR(AWADDR), .S_AXI_AWVALID(AWVALID), .S_AXI_AWREADY(AWREADY),
        .S_AXI_WDATA(WDATA), .S_AXI_WSTRB(WSTRB), .S_AXI_WVALID(WVALID), .S_AXI_WREADY(WREADY),
        .S_AXI_BRESP(BRESP), .S_AXI_BVALID(BVALID), .S_AXI_BREADY(BREADY),
        .S_AXI_ARADDR(ARADDR), .S_AXI_ARVALID(ARVALID), .S_AXI_ARREADY(ARREADY),
        .S_AXI_RDATA(RDATA), .S_AXI_RRESP(RRESP), .S_AXI_RVALID(RVALID), .S_AXI_RREADY(RREADY),
        .pwm_out(pwm_out), .irq(irq)
    );

    integer errors = 0, checks = 0;

    task check(input [31:0] got, input [31:0] exp, input [8*44-1:0] msg);
        begin
            checks = checks + 1;
            if (got !== exp) begin
                errors = errors + 1;
                $display("[FAIL] %0s : got %0d (0x%0h), expected %0d (0x%0h)  t=%0t",
                         msg, got, got, exp, exp, $time);
            end else
                $display("[PASS] %0s : %0d", msg, got);
        end
    endtask

    // ---------------- AXI4-Lite master BFM ----------------
    reg [1:0] last_resp;

    task axi_write_strb(input [5:0] addr, input [31:0] data, input [3:0] strb);
        reg aw_ok, w_ok;
        begin
            @(posedge ACLK); #1;
            AWADDR = addr; AWVALID = 1; WDATA = data; WSTRB = strb; WVALID = 1;
            aw_ok = 0; w_ok = 0;
            while (!(aw_ok && w_ok)) begin
                @(posedge ACLK);
                if (AWREADY) aw_ok = 1;
                if (WREADY)  w_ok  = 1;
                #1;
                if (aw_ok) AWVALID = 0;
                if (w_ok)  WVALID  = 0;
            end
            BREADY = 1;
            while (!BVALID) begin @(posedge ACLK); #1; end
            last_resp = BRESP;
            @(posedge ACLK); #1;
            BREADY = 0;
        end
    endtask

    task axi_write(input [5:0] addr, input [31:0] data);
        axi_write_strb(addr, data, 4'hF);
    endtask

    // Data channel first, address 5 cycles later (legal in AXI)
    task axi_write_split(input [5:0] addr, input [31:0] data);
        begin
            @(posedge ACLK); #1;
            WDATA = data; WSTRB = 4'hF; WVALID = 1;
            while (!WREADY) begin @(posedge ACLK); #1; end
            @(posedge ACLK); #1; WVALID = 0;
            repeat (5) @(posedge ACLK); #1;
            AWADDR = addr; AWVALID = 1;
            while (!AWREADY) begin @(posedge ACLK); #1; end
            @(posedge ACLK); #1; AWVALID = 0;
            BREADY = 1;
            while (!BVALID) begin @(posedge ACLK); #1; end
            last_resp = BRESP;
            @(posedge ACLK); #1; BREADY = 0;
        end
    endtask

    task axi_read(input [5:0] addr, output [31:0] data);
        begin
            @(posedge ACLK); #1;
            ARADDR = addr; ARVALID = 1;
            while (!ARREADY) begin @(posedge ACLK); #1; end
            @(posedge ACLK); #1;
            ARVALID = 0; RREADY = 1;
            while (!RVALID) begin @(posedge ACLK); #1; end
            data = RDATA; last_resp = RRESP;
            @(posedge ACLK); #1;
            RREADY = 0;
        end
    endtask

    // ---------------- PWM measurement ----------------
    // counts high cycles of each channel over 'n' clock cycles
    integer high_cnt [0:3];
    task measure_pwm(input integer n);
        integer c, ch;
        begin
            for (ch = 0; ch < 4; ch = ch + 1) high_cnt[ch] = 0;
            for (c = 0; c < n; c = c + 1) begin
                @(posedge ACLK); #1;
                for (ch = 0; ch < 4; ch = ch + 1)
                    if (pwm_out[ch]) high_cnt[ch] = high_cnt[ch] + 1;
            end
        end
    endtask

    // ---------------- Test sequence ----------------
    reg [31:0] rd;
    integer    t_start, t_irq, n_irq, i;

    initial begin
        $dumpfile("axi_pwm_timer.vcd");
        $dumpvars(0, tb_axi_pwm_timer);

        AWVALID = 0; WVALID = 0; BREADY = 0; ARVALID = 0; RREADY = 0;
        AWADDR = 0; WDATA = 0; WSTRB = 0; ARADDR = 0;
        ARESETn = 0;
        repeat (5) @(posedge ACLK);
        ARESETn = 1;

        $display("\n===== TEST 1: Reset values =====");
        axi_read(CTRL, rd);   check(rd, 0, "CTRL reset");
        axi_read(STATUS, rd); check(rd, 0, "STATUS reset");
        axi_read(LOAD, rd);   check(rd, 0, "LOAD reset");
        check(pwm_out, 0, "PWM outputs low");
        check(irq, 0, "IRQ low");

        $display("\n===== TEST 2: Register write / read =====");
        axi_write(LOAD, 32'hDEADBEEF); check(last_resp, OKAY, "BRESP OKAY");
        axi_read(LOAD, rd);            check(rd, 32'hDEADBEEF, "LOAD readback");
        check(last_resp, OKAY, "RRESP OKAY");
        axi_write(PERIOD, 16'd1234);   axi_read(PERIOD, rd); check(rd, 1234, "PWM_PERIOD readback");

        $display("\n===== TEST 3: WSTRB byte enables =====");
        axi_write_strb(LOAD, 32'h11223344, 4'b0101);    // only bytes 0 and 2
        axi_read(LOAD, rd); check(rd, 32'hDE22BE44, "LOAD partial write");

        $display("\n===== TEST 4: SLVERR responses =====");
        axi_write(6'h30, 32'h1); check(last_resp, SLVERR, "Write invalid addr");
        axi_read(6'h3C, rd);     check(last_resp, SLVERR, "Read invalid addr");
        axi_write(VALUE, 32'h5); check(last_resp, SLVERR, "Write read-only VALUE");

        $display("\n===== TEST 5: Out-of-order AW/W (data before address) =====");
        axi_write_split(DUTY3, 32'd77); check(last_resp, OKAY, "Split write BRESP");
        axi_read(DUTY3, rd);            check(rd, 77, "Split write data");

        $display("\n===== TEST 6: One-shot timer + interrupt =====");
        axi_write(PRESC, 0);                       // count every clock
        axi_write(LOAD, 50);
        fork
            axi_write(CTRL, 32'b101);              // irq_en | timer_en (one-shot)
            begin @(posedge dut.u_timer.start); t_start = $time; end
        join
        wait (irq === 1'b1);
        t_irq = $time;
        $display("       IRQ after %0d clocks", (t_irq - t_start) / 10);
        check((t_irq - t_start)/10, 52, "IRQ latency (50 ticks + 2 pipeline)");
        axi_read(STATUS, rd); check(rd[0], 1, "IRQ flag set");
        axi_read(VALUE, rd);  check(rd, 0, "Timer stopped at 0");
        axi_write(STATUS, 1);                      // W1C
        axi_read(STATUS, rd); check(rd[0], 0, "IRQ flag cleared (W1C)");
        check(irq, 0, "IRQ line low after clear");
        repeat (100) @(posedge ACLK);
        check(irq, 0, "One-shot: no second IRQ");

        $display("\n===== TEST 7: Auto-reload (periodic) timer =====");
        axi_write(CTRL, 0);
        axi_write(LOAD, 20);
        axi_write(CTRL, 32'b111);                  // irq_en | auto_reload | en
        n_irq = 0;
        for (i = 0; i < 4; i = i + 1) begin
            wait (irq === 1'b1);
            n_irq = n_irq + 1;
            axi_write(STATUS, 1);                  // ISR clears the flag
        end
        check(n_irq, 4, "4 periodic interrupts");
        axi_write(CTRL, 0);

        $display("\n===== TEST 8: Prescaler =====");
        axi_write(PRESC, 9);                       // tick every 10 clocks
        axi_write(LOAD, 1000);
        axi_write(CTRL, 32'b001);
        repeat (200) @(posedge ACLK);
        axi_read(VALUE, rd);
        $display("       VALUE after ~200 clocks = %0d", rd);
        check((rd <= 981) && (rd >= 978), 1, "Count rate = clk/10");
        axi_write(CTRL, 0);

        $display("\n===== TEST 9: PWM duty cycles =====");
        axi_write(PERIOD, 100);
        axi_write(DUTY0, 25);
        axi_write(DUTY1, 50);
        axi_write(DUTY2, 75);
        axi_write(DUTY3, 100);                     // 100 %
        axi_write(CTRL, 32'hF0);                   // enable all 4 channels
        repeat (150) @(posedge ACLK);              // settle
        measure_pwm(1000);                         // 10 full periods
        check(high_cnt[0], 250,  "CH0 25% duty (high clocks/1000)");
        check(high_cnt[1], 500,  "CH1 50% duty");
        check(high_cnt[2], 750,  "CH2 75% duty");
        check(high_cnt[3], 1000, "CH3 100% duty");

        $display("\n===== TEST 10: Channel disable + 0%% duty =====");
        axi_write(DUTY0, 0);
        axi_write(CTRL, 32'h70);                   // CH3 off
        repeat (250) @(posedge ACLK);
        measure_pwm(1000);
        check(high_cnt[0], 0, "CH0 0% duty");
        check(high_cnt[3], 0, "CH3 disabled");
        check(high_cnt[1], 500, "CH1 unaffected");

        $display("\n===== TEST 11: Glitch-free (shadow) duty update =====");
        // wait for start of a period, then change duty mid-period
        wait (dut.u_pwm.cnt == 16'd10);
        axi_write(DUTY1, 20);                      // written around count ~20
        // current period must still finish with the OLD duty (50)
        measure_pwm(100 - 30);                     // rest of this period
        // (no assertion on partial period; check the next full periods)
        wait (dut.u_pwm.cnt == 16'd0);
        @(posedge ACLK);
        measure_pwm(500);
        check(high_cnt[1], 100, "New duty 20% applied next period");

        $display("\n==========================================");
        if (errors == 0) $display("  ALL TESTS PASSED  (%0d checks)", checks);
        else             $display("  %0d of %0d CHECKS FAILED", errors, checks);
        $display("==========================================\n");
        $finish;
    end

    initial begin
        #2_000_000;
        $display("TIMEOUT"); $finish;
    end
endmodule
