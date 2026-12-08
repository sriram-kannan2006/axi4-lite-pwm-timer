// ============================================================================
// pwm.v
// N-channel PWM generator sharing one period counter.
//  - Output i is high while counter < duty[i]   (duty >= period gives 100%).
//  - Glitch-free update: new period/duty values written by software are
//    held in shadow registers and only take effect at the start of the next
//    PWM period (same scheme used in Arm Cortex-M MCU timers).
// ============================================================================
module pwm #(
    parameter N = 4
)(
    input  wire          clk,
    input  wire          rst_n,
    input  wire [N-1:0]  ch_en,
    input  wire [15:0]   period,           // in clock cycles (shadow)
    input  wire [16*N-1:0] duty,           // packed duty values (shadow)
    output reg  [N-1:0]  pwm_out
);
    reg [15:0]     cnt;
    reg [15:0]     period_act;
    reg [16*N-1:0] duty_act;               // active (applied) values

    wire any_en     = |ch_en;
    wire period_end = (cnt >= period_act - 1'b1);

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt        <= 0;
            period_act <= 0;
            duty_act   <= 0;
            pwm_out    <= 0;
        end else begin
            if (!any_en) begin
                cnt        <= 0;
                period_act <= period;      // load immediately while idle
                duty_act   <= duty;
                pwm_out    <= 0;
            end else begin
                if (period_end || period_act == 0) begin
                    cnt        <= 0;
                    period_act <= period;  // shadow -> active at boundary
                    duty_act   <= duty;
                end else begin
                    cnt <= cnt + 1'b1;
                end
                for (i = 0; i < N; i = i + 1) begin
                    // output for the CURRENT count value
                    pwm_out[i] <= ch_en[i] && (period_act != 0) &&
                                  (cnt < duty_act[16*i +: 16]);
                end
            end
        end
    end
endmodule
