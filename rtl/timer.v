// ============================================================================
// timer.v
// 32-bit down-counting timer with programmable prescaler.
//  - Counts down once every (prescaler + 1) clock cycles.
//  - Loads LOAD value when enabled; on reaching 0 it raises 'expired' (1 cycle).
//  - Auto-reload mode: reloads LOAD and continues (periodic interrupt).
//    One-shot mode: stops at 0.
// ============================================================================
module timer (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,
    input  wire        auto_reload,
    input  wire [15:0] prescaler,
    input  wire [31:0] load,
    output reg  [31:0] value,
    output reg         expired          // 1-cycle pulse when count reaches 0
);
    reg [15:0] pre_cnt;
    reg        enable_d;
    reg        stopped;                 // one-shot finished

    wire tick  = (pre_cnt == prescaler);
    wire start = enable & ~enable_d;    // rising edge of enable

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pre_cnt  <= 0;
            value    <= 0;
            expired  <= 1'b0;
            enable_d <= 1'b0;
            stopped  <= 1'b0;
        end else begin
            enable_d <= enable;
            expired  <= 1'b0;

            if (!enable) begin
                pre_cnt <= 0;
                stopped <= 1'b0;
            end else if (start) begin
                pre_cnt <= 0;
                value   <= load;
                stopped <= 1'b0;
            end else if (!stopped) begin
                pre_cnt <= tick ? 16'd0 : pre_cnt + 1'b1;
                if (tick) begin
                    if (value == 0) begin
                        // (load of 0 is treated as already expired)
                        expired <= 1'b1;
                        if (auto_reload) value   <= load;
                        else             stopped <= 1'b1;
                    end else if (value == 1) begin
                        value   <= 0;
                        expired <= 1'b1;
                        if (auto_reload) value   <= load;
                        else             stopped <= 1'b1;
                    end else begin
                        value <= value - 1'b1;
                    end
                end
            end
        end
    end
endmodule
