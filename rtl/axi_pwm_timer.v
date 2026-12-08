// ============================================================================
// axi_pwm_timer.v
// AXI4-Lite peripheral: 32-bit timer with interrupt + 4-channel PWM.
//
// Register map (byte offsets):
//   0x00 CTRL       RW [0] timer_en  [1] auto_reload  [2] timer_irq_en
//                      [7:4] pwm_ch_en[3:0]
//   0x04 STATUS     R  [0] timer_irq_flag        W1C: write 1 to bit 0 to clear
//   0x08 PRESCALER  RW [15:0] timer counts every (PRESCALER+1) clocks
//   0x0C LOAD       RW [31:0] timer start / reload value
//   0x10 VALUE      R  [31:0] current timer count
//   0x14 PWM_PERIOD RW [15:0] PWM period in clock cycles
//   0x18 PWM_DUTY0  RW [15:0] channel 0 high time (clock cycles)
//   0x1C PWM_DUTY1  RW
//   0x20 PWM_DUTY2  RW
//   0x24 PWM_DUTY3  RW
//   other           SLVERR response
// ============================================================================
module axi_pwm_timer (
    input  wire        ACLK,
    input  wire        ARESETn,
    // AXI4-Lite slave
    input  wire [5:0]  S_AXI_AWADDR,
    input  wire        S_AXI_AWVALID,
    output wire        S_AXI_AWREADY,
    input  wire [31:0] S_AXI_WDATA,
    input  wire [3:0]  S_AXI_WSTRB,
    input  wire        S_AXI_WVALID,
    output wire        S_AXI_WREADY,
    output wire [1:0]  S_AXI_BRESP,
    output wire        S_AXI_BVALID,
    input  wire        S_AXI_BREADY,
    input  wire [5:0]  S_AXI_ARADDR,
    input  wire        S_AXI_ARVALID,
    output wire        S_AXI_ARREADY,
    output wire [31:0] S_AXI_RDATA,
    output wire [1:0]  S_AXI_RRESP,
    output wire        S_AXI_RVALID,
    input  wire        S_AXI_RREADY,
    // Outputs
    output wire [3:0]  pwm_out,
    output wire        irq
);
    localparam A_CTRL = 6'h00, A_STATUS = 6'h04, A_PRESC = 6'h08,
               A_LOAD = 6'h0C, A_VALUE  = 6'h10, A_PERIOD = 6'h14,
               A_DUTY0 = 6'h18, A_DUTY1 = 6'h1C, A_DUTY2 = 6'h20, A_DUTY3 = 6'h24;

    // ---------------- AXI4-Lite interface ----------------
    wire        reg_wr, reg_rd;
    wire [5:0]  reg_waddr, reg_raddr;
    wire [31:0] reg_wdata;
    wire [3:0]  reg_wstrb;
    reg  [31:0] reg_rdata;
    wire        reg_werr, reg_rerr;

    axi_lite_slave_if #(.ADDR_W(6), .DATA_W(32)) u_axi (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .AWADDR(S_AXI_AWADDR), .AWVALID(S_AXI_AWVALID), .AWREADY(S_AXI_AWREADY),
        .WDATA(S_AXI_WDATA), .WSTRB(S_AXI_WSTRB), .WVALID(S_AXI_WVALID), .WREADY(S_AXI_WREADY),
        .BRESP(S_AXI_BRESP), .BVALID(S_AXI_BVALID), .BREADY(S_AXI_BREADY),
        .ARADDR(S_AXI_ARADDR), .ARVALID(S_AXI_ARVALID), .ARREADY(S_AXI_ARREADY),
        .RDATA(S_AXI_RDATA), .RRESP(S_AXI_RRESP), .RVALID(S_AXI_RVALID), .RREADY(S_AXI_RREADY),
        .reg_wr(reg_wr), .reg_waddr(reg_waddr), .reg_wdata(reg_wdata), .reg_wstrb(reg_wstrb),
        .reg_werr(reg_werr),
        .reg_rd(reg_rd), .reg_raddr(reg_raddr), .reg_rdata(reg_rdata), .reg_rerr(reg_rerr)
    );

    function addr_ok(input [5:0] a);
        addr_ok = (a == A_CTRL)  || (a == A_STATUS) || (a == A_PRESC) ||
                  (a == A_LOAD)  || (a == A_VALUE)  || (a == A_PERIOD) ||
                  (a == A_DUTY0) || (a == A_DUTY1)  || (a == A_DUTY2) || (a == A_DUTY3);
    endfunction

    assign reg_werr = !addr_ok(reg_waddr) || (reg_waddr == A_VALUE);  // VALUE is read-only
    assign reg_rerr = !addr_ok(reg_raddr);

    // ---------------- Registers ----------------
    reg [7:0]  ctrl;
    reg [15:0] prescaler;
    reg [31:0] load;
    reg [15:0] pwm_period;
    reg [15:0] duty0, duty1, duty2, duty3;
    reg        irq_flag;

    wire [31:0] timer_value;
    wire        timer_expired;

    // byte-enable merge
    function [31:0] wmerge(input [31:0] old, input [31:0] nw, input [3:0] strb);
        integer b;
        begin
            for (b = 0; b < 4; b = b + 1)
                wmerge[8*b +: 8] = strb[b] ? nw[8*b +: 8] : old[8*b +: 8];
        end
    endfunction

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            ctrl       <= 0;
            prescaler  <= 0;
            load       <= 0;
            pwm_period <= 0;
            duty0 <= 0; duty1 <= 0; duty2 <= 0; duty3 <= 0;
            irq_flag   <= 1'b0;
        end else begin
            if (reg_wr && !reg_werr) begin
                case (reg_waddr)
                    A_CTRL:   ctrl       <= wmerge({24'h0, ctrl},      reg_wdata, reg_wstrb);
                    A_PRESC:  prescaler  <= wmerge({16'h0, prescaler}, reg_wdata, reg_wstrb);
                    A_LOAD:   load       <= wmerge(load,               reg_wdata, reg_wstrb);
                    A_PERIOD: pwm_period <= wmerge({16'h0, pwm_period},reg_wdata, reg_wstrb);
                    A_DUTY0:  duty0    <= wmerge({16'h0, duty0},   reg_wdata, reg_wstrb);
                    A_DUTY1:  duty1    <= wmerge({16'h0, duty1},   reg_wdata, reg_wstrb);
                    A_DUTY2:  duty2    <= wmerge({16'h0, duty2},   reg_wdata, reg_wstrb);
                    A_DUTY3:  duty3    <= wmerge({16'h0, duty3},   reg_wdata, reg_wstrb);
                    default: ;
                endcase
            end
            // interrupt flag: hardware set has priority over W1C
            if (timer_expired)
                irq_flag <= 1'b1;
            else if (reg_wr && reg_waddr == A_STATUS && reg_wstrb[0] && reg_wdata[0])
                irq_flag <= 1'b0;
        end
    end

    // ---------------- Read mux ----------------
    always @(*) begin
        case (reg_raddr)
            A_CTRL:   reg_rdata = {24'h0, ctrl};
            A_STATUS: reg_rdata = {31'h0, irq_flag};
            A_PRESC:  reg_rdata = {16'h0, prescaler};
            A_LOAD:   reg_rdata = load;
            A_VALUE:  reg_rdata = timer_value;
            A_PERIOD: reg_rdata = {16'h0, pwm_period};
            A_DUTY0:  reg_rdata = {16'h0, duty0};
            A_DUTY1:  reg_rdata = {16'h0, duty1};
            A_DUTY2:  reg_rdata = {16'h0, duty2};
            A_DUTY3:  reg_rdata = {16'h0, duty3};
            default:  reg_rdata = 32'h0;
        endcase
    end

    // ---------------- Timer ----------------
    timer u_timer (
        .clk(ACLK), .rst_n(ARESETn),
        .enable(ctrl[0]), .auto_reload(ctrl[1]),
        .prescaler(prescaler), .load(load),
        .value(timer_value), .expired(timer_expired)
    );

    assign irq = irq_flag & ctrl[2];

    // ---------------- PWM ----------------
    pwm #(.N(4)) u_pwm (
        .clk(ACLK), .rst_n(ARESETn),
        .ch_en(ctrl[7:4]), .period(pwm_period),
        .duty({duty3, duty2, duty1, duty0}),
        .pwm_out(pwm_out)
    );
endmodule
