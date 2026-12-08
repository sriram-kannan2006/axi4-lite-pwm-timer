// ============================================================================
// axi_lite_slave_if.v
// Generic AMBA AXI4-Lite slave interface -> simple register bus.
//  - Write address (AW) and write data (W) channels are accepted independently,
//    in any order, then a single register write is issued and a B response sent.
//  - Read address (AR) accepted, one-cycle register read, R response returned.
//  - Supports WSTRB byte enables.
//  - The register block reports an invalid address via reg_err -> SLVERR (2'b10).
// ============================================================================
module axi_lite_slave_if #(
    parameter ADDR_W = 6,
    parameter DATA_W = 32
)(
    input  wire                 ACLK,
    input  wire                 ARESETn,
    // Write address channel
    input  wire [ADDR_W-1:0]    AWADDR,
    input  wire                 AWVALID,
    output reg                  AWREADY,
    // Write data channel
    input  wire [DATA_W-1:0]    WDATA,
    input  wire [DATA_W/8-1:0]  WSTRB,
    input  wire                 WVALID,
    output reg                  WREADY,
    // Write response channel
    output reg  [1:0]           BRESP,
    output reg                  BVALID,
    input  wire                 BREADY,
    // Read address channel
    input  wire [ADDR_W-1:0]    ARADDR,
    input  wire                 ARVALID,
    output reg                  ARREADY,
    // Read data channel
    output reg  [DATA_W-1:0]    RDATA,
    output reg  [1:0]           RRESP,
    output reg                  RVALID,
    input  wire                 RREADY,
    // Register bus
    output reg                  reg_wr,
    output reg  [ADDR_W-1:0]    reg_waddr,
    output reg  [DATA_W-1:0]    reg_wdata,
    output reg  [DATA_W/8-1:0]  reg_wstrb,
    input  wire                 reg_werr,
    output wire                 reg_rd,
    output wire [ADDR_W-1:0]    reg_raddr,
    input  wire [DATA_W-1:0]    reg_rdata,
    input  wire                 reg_rerr
);
    localparam RESP_OKAY   = 2'b00,
               RESP_SLVERR = 2'b10;

    // ---------------- Write path ----------------
    // latch the error flag of the write that was just performed
    reg reg_werr_q;
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn)    reg_werr_q <= 1'b0;
        else if (reg_wr) reg_werr_q <= reg_werr;
    end

    reg aw_done, w_done;                 // channel already captured
    reg wr_pending;                      // register write issued, waiting for B

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            AWREADY   <= 1'b0;
            WREADY    <= 1'b0;
            aw_done   <= 1'b0;
            w_done    <= 1'b0;
            reg_wr    <= 1'b0;
            reg_waddr <= 0;
            reg_wdata <= 0;
            reg_wstrb <= 0;
            wr_pending<= 1'b0;
            BVALID    <= 1'b0;
            BRESP     <= RESP_OKAY;
        end else begin
            reg_wr  <= 1'b0;
            AWREADY <= 1'b0;
            WREADY  <= 1'b0;

            // capture address
            if (AWVALID && !aw_done && !AWREADY && !BVALID && !wr_pending) begin
                AWREADY   <= 1'b1;
                aw_done   <= 1'b1;
                reg_waddr <= AWADDR;
            end
            // capture data
            if (WVALID && !w_done && !WREADY && !BVALID && !wr_pending) begin
                WREADY    <= 1'b1;
                w_done    <= 1'b1;
                reg_wdata <= WDATA;
                reg_wstrb <= WSTRB;
            end
            // both captured -> issue register write
            if (aw_done && w_done && !wr_pending && !BVALID) begin
                reg_wr     <= 1'b1;
                wr_pending <= 1'b1;
            end
            // one cycle after the write, send the response
            if (wr_pending && !reg_wr && !BVALID) begin
                BVALID     <= 1'b1;
                BRESP      <= reg_werr_q ? RESP_SLVERR : RESP_OKAY;
            end
            if (BVALID && BREADY) begin
                BVALID     <= 1'b0;
                wr_pending <= 1'b0;
                aw_done    <= 1'b0;
                w_done     <= 1'b0;
            end
        end
    end

    // ---------------- Read path ----------------
    assign reg_rd    = ARVALID && ARREADY;
    assign reg_raddr = ARADDR;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            ARREADY <= 1'b0;
            RVALID  <= 1'b0;
            RDATA   <= 0;
            RRESP   <= RESP_OKAY;
        end else begin
            ARREADY <= 1'b0;
            if (ARVALID && !ARREADY && !RVALID) begin
                ARREADY <= 1'b1;                 // handshake next edge
            end
            if (ARVALID && ARREADY) begin        // address accepted: return data
                RVALID <= 1'b1;
                RDATA  <= reg_rdata;
                RRESP  <= reg_rerr ? RESP_SLVERR : RESP_OKAY;
            end else if (RVALID && RREADY) begin
                RVALID <= 1'b0;
            end
        end
    end
endmodule
