`include "riscv_defs.v"

module CSR (
    input         clk,
    input         rst_n,
    input  [11:0] addr_i,
    output reg [31:0] rd_data_o,
    output reg        valid_o,
    input         wr_en_i,
    input  [31:0] wr_data_i,

    input         trap_i,
    input  [31:0] trap_pc_i,
    input  [31:0] trap_cause_i,
    input  [31:0] trap_value_i,
    input         mret_i,
    output [31:0] trap_vector_o,
    output [31:0] return_pc_o
);

reg [63:0] mcycle;
reg [31:0] mtvec, mepc, mcause, mtval, mscratch;
reg mie, mpie;

// This core runs in M-mode. MPP is fixed to M and mtvec supports Direct mode.
assign trap_vector_o = mtvec;
assign return_pc_o = mepc;

always @(*) begin
    valid_o = 1'b1;
    case (addr_i)
        `CSR_MSTATUS:  rd_data_o = {19'b0, 2'b11, 3'b0, mpie, 3'b0, mie, 3'b0};
        `CSR_MTVEC:    rd_data_o = mtvec;
        `CSR_MEPC:     rd_data_o = mepc;
        `CSR_MCAUSE:   rd_data_o = mcause;
        `CSR_MTVAL:    rd_data_o = mtval;
        `CSR_MSCRATCH: rd_data_o = mscratch;
        `CSR_MCYCLE:   rd_data_o = mcycle[31:0];
        `CSR_MCYCLEH:  rd_data_o = mcycle[63:32];
        default: begin
            rd_data_o = 32'b0;
            valid_o = 1'b0;
        end
    endcase
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        mcycle <= 64'b0;
    else if (wr_en_i && addr_i == `CSR_MCYCLE)
        mcycle[31:0] <= wr_data_i;
    else if (wr_en_i && addr_i == `CSR_MCYCLEH)
        mcycle[63:32] <= wr_data_i;
    else
        mcycle <= mcycle + 64'd1;
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        mtvec <= 32'b0;
        mepc <= 32'b0;
        mcause <= 32'b0;
        mtval <= 32'b0;
        mscratch <= 32'b0;
        mie <= 1'b0;
        mpie <= 1'b0;
    end else if (trap_i) begin
        mepc <= {trap_pc_i[31:2], 2'b0};
        mcause <= trap_cause_i;
        mtval <= trap_value_i;
        mpie <= mie;
        mie <= 1'b0;
    end else if (mret_i) begin
        mie <= mpie;
        mpie <= 1'b1;
    end else if (wr_en_i) begin
        case (addr_i)
            `CSR_MSTATUS: {mpie, mie} <= {wr_data_i[7], wr_data_i[3]};
            `CSR_MTVEC: mtvec <= {wr_data_i[31:2], 2'b0};
            `CSR_MEPC: mepc <= {wr_data_i[31:2], 2'b0};
            `CSR_MCAUSE: mcause <= wr_data_i;
            `CSR_MTVAL: mtval <= wr_data_i;
            `CSR_MSCRATCH: mscratch <= wr_data_i;
            default: ;
        endcase
    end
end

endmodule
