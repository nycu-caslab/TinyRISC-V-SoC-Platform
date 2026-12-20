`timescale 1ns/1ps

module cpu_faults_tb;
    localparam DDR_BASE = 32'h60000000;
    localparam TEST_RAM = 32'h60010000;
    localparam TEST_MMIO = 32'h40010000;
    localparam UART_BASE = 32'h40005000;
    localparam [3:0] EXPECTED_STROBES [0:6] = '{4'h1, 4'hc, 4'h2, 4'h4, 4'h8, 4'h3, 4'hf};
    localparam [7:0] BOOT_BYTES [0:3] = '{8'h53, 8'h59, 8'h4e, 8'h43};

    reg clk = 0;
    always #5 clk = ~clk;
    reg rst_n = 0;

    wire ireq, dreq, dwreq;
    wire [31:0] iaddr, daddr;
    reg icomp = 0, dcomp = 0, dsuccess = 0, dwcomp = 0, dwsuccess = 0;
    reg [255:0] idata = 0, ddata = 0;
    wire [255:0] dwdata;
    reg [31:0] instructions [0:2047];
    reg [31:0] ram_word = 32'h5b12c980;
    int read_wait = 0;
    bit read_success;
    bit failed_read, failed_split_read, failed_store_fill;
    int ram_writes = 0;

    wire awvalid, wvalid, bready, arvalid, rready;
    wire [31:0] awaddr, wdata, araddr;
    wire [3:0] wstrb;
    reg [31:0] rdata = 0;
    reg [1:0] bresp = 0, rresp = 0;
    reg bvalid = 0, rvalid = 0;
    reg [31:0] mmio_word = 32'h12345678;
    bit aw_received, w_received;
    reg [31:0] write_addr, write_data;
    reg [3:0] write_mask;
    int cycles = 0, uart_writes = 0, mmio_writes = 0, traps = 0;
    wire awready = (cycles % 4 == 0) && !aw_received;
    wire wready = (cycles % 4 == 2) && !w_received;
    bit aw_stalled, w_stalled;
    reg [31:0] stalled_addr, stalled_data;
    reg [3:0] stalled_mask;
    reg [31:0] last_pc;
    bit pending_during_read;

    CPU dut (
        .clk(clk), .rst_n(rst_n),
        .ibus_rm_rdy(1'b1), .ibus_rm_success(icomp), .ibus_rm_complete(icomp),
        .ibus_rm_data(idata), .ibus_req_rm(ireq), .ibus_rm_addr(iaddr),
        .dbus_rm_addr(daddr), .dbus_rm_rdy(1'b1), .dbus_rm_data(ddata),
        .dbus_rm_success(dsuccess), .dbus_rm_complete(dcomp), .dbus_rm_vld(dreq),
        .dbus_wm_rdy(1'b1), .dbus_wm_data(dwdata), .dbus_wm_vld(dwreq),
        .dbus_wm_success(dwsuccess), .dbus_wm_complete(dwcomp),
        .m_axi_lite_awvalid(awvalid), .m_axi_lite_awready(awready), .m_axi_lite_awaddr(awaddr),
        .m_axi_lite_wvalid(wvalid), .m_axi_lite_wready(wready), .m_axi_lite_wdata(wdata),
        .m_axi_lite_wstrb(wstrb), .m_axi_lite_bvalid(bvalid), .m_axi_lite_bready(bready),
        .m_axi_lite_bresp(bresp), .m_axi_lite_arvalid(arvalid), .m_axi_lite_arready(!rvalid),
        .m_axi_lite_araddr(araddr), .m_axi_lite_rvalid(rvalid), .m_axi_lite_rready(rready),
        .m_axi_lite_rdata(rdata), .m_axi_lite_rresp(rresp), .npu_out(32'b0), .npu_done(1'b0)
    );

    always @(posedge clk) if (rst_n) begin
        icomp <= ireq;
        if (ireq) begin
            for (int i = 0; i < 8; i++)
                idata[32*i +: 32] <= instructions[((iaddr - DDR_BASE) >> 5) * 8 + i];
        end

        // Delay D-side completion so the younger independent ALU can reach the pending slot.
        dcomp <= (read_wait == 1);
        dsuccess <= (read_wait == 1) && read_success;
        if (read_wait != 0)
            read_wait <= read_wait - 1;
        if (dreq) begin
            if (read_wait != 0) $fatal(1, "Overlapping D-cache reads");
            read_wait <= 8;
            read_success <= 1;
            case (daddr)
                TEST_RAM: begin
                    ddata <= {224'b0, ram_word};
                    if (!failed_read) begin
                        failed_read <= 1;
                        read_success <= 0;
                    end
                end
                TEST_RAM + 32: begin
                    ddata <= {224'b0, 32'h12345678};
                    if (!failed_split_read) begin
                        failed_split_read <= 1;
                        read_success <= 0;
                    end
                end
                TEST_RAM + 256: begin
                    ddata <= 0;
                    if (!failed_store_fill) begin
                        failed_store_fill <= 1;
                        read_success <= 0;
                    end
                end
                default: ddata <= 0;
            endcase
        end
        dwcomp <= dwreq;
        if (dwreq) begin
            if (daddr != TEST_RAM || dwdata[31:0] != (ram_writes < 2 ? 32'd222 : 32'd223))
                $fatal(1, "Unexpected writeback at %08x, data %08x", daddr, dwdata[31:0]);
            ram_writes <= ram_writes + 1;
            dwsuccess <= ((ram_writes & 1) != 0);
            if ((ram_writes & 1) != 0) ram_word <= dwdata[31:0];
        end

        cycles <= cycles + 1;
        if (aw_stalled && (!awvalid || awaddr != stalled_addr))
            $fatal(1, "AW changed under backpressure");
        if (w_stalled && (!wvalid || {wstrb, wdata} != {stalled_mask, stalled_data}))
            $fatal(1, "WDATA/WSTRB changed under backpressure");
        aw_stalled <= awvalid && !awready;
        w_stalled <= wvalid && !wready;
        stalled_addr <= awaddr;
        stalled_data <= wdata;
        stalled_mask <= wstrb;

        if (awvalid && awready) begin
            aw_received <= 1;
            write_addr <= awaddr;
        end
        if (wvalid && wready) begin
            w_received <= 1;
            write_data <= wdata;
            write_mask <= wstrb;
        end
        if (bvalid && bready) bvalid <= 0;
        if (aw_received && w_received && !bvalid) begin
            aw_received <= 0;
            w_received <= 0;
            bvalid <= 1;
            bresp <= 0;
            case (write_addr)
                UART_BASE + 4: begin
                    if (write_mask != 4'hf)
                        $fatal(1, "UART got a partial store");
                    if (uart_writes < 4 && write_data[7:0] != BOOT_BYTES[uart_writes])
                        $fatal(1, "Incorrect BootROM SYNC byte");
                    uart_writes <= uart_writes + 1;
                end
                TEST_MMIO: begin
                    if (mmio_writes >= 7 || write_mask != EXPECTED_STROBES[mmio_writes])
                        $fatal(1, "Unexpected byte lanes for MMIO write %0d: %04b", mmio_writes, write_mask);
                    mmio_writes <= mmio_writes + 1;
                    for (int i = 0; i < 4; i++)
                        if (write_mask[i]) mmio_word[8*i +: 8] <= write_data[8*i +: 8];
                end
                TEST_MMIO + 4: bresp <= 2'b10;
                default: $fatal(1, "Unexpected MMIO write at %08x", write_addr);
            endcase
        end
        if (rvalid && rready) rvalid <= 0;
        if (arvalid && !rvalid) begin
            rvalid <= 1;
            rresp <= 0;
            case (araddr)
                UART_BASE: rdata <= 32'd68;        // BootROM receives 'D'
                UART_BASE + 8: rdata <= 32'd1;    // RX ready and TX writable
                TEST_MMIO: rdata <= mmio_word;
                TEST_MMIO + 4: rresp <= 2'b10;
                default: $fatal(1, "Unexpected MMIO read at %08x", araddr);
            endcase
        end

        if (dut.u_Backend.trap_valid) begin
            traps <= traps + 1;
            $display("trap cause=%0d pc=%08x value=%08x", dut.u_Backend.trap_cause,
                     dut.u_Backend.trap_pc, dut.u_Backend.trap_value);
            if (dut.u_Backend.mem_fault && dut.u_Backend.trap_cause == 5 &&
                dut.u_Backend.trap_value == TEST_RAM)
                pending_during_read <= dut.u_Backend.buffer_valid;
        end
        if (dut.u_Backend.EX_pc_valid_out && dut.u_Backend.EX_done &&
            dut.u_Backend.EX_inst_out != 32'h0000006f)
            last_pc <= dut.u_Backend.EX_pc_out;
    end

    initial begin
        $readmemh("cpu_faults.hex", instructions);
        repeat (4) @(negedge clk);
        #1 rst_n = 1;
        repeat (20000) begin
            @(posedge clk);
            #1;
            case (dut.u_Backend.m_Register.regs[31])
                32'hffffffff: $fatal(1, "Firmware assertion failed at %08x after %0d traps", last_pc, traps);
                1: begin
                    if (traps != 15 || !pending_during_read || ram_writes != 4 || ram_word != 223 ||
                        mmio_writes != 7 || uart_writes != 5 || mmio_word != 32'h89abcdef)
                        $fatal(1, "Fault, eviction, BootROM, or MMIO coverage incomplete");
                    $display("PASS: 15 traps, dirty-line retries, and AXI byte lanes");
                    $finish;
                end
                default: ;
            endcase
        end
        $fatal(1, "Timeout at PC %08x after %0d traps", last_pc, traps);
    end
endmodule
