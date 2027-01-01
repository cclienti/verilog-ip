// SPDX-License-Identifier: CERN-OHL-P-2.0
// Copyright (c) 2026 Christophe Clienti
//
// This source describes Open Hardware and is licensed under the CERN-OHL-P v2.
// You may redistribute and modify this file under the terms of the CERN-OHL-P v2
// (https://ohwr.org/cern_ohl_p_v2.txt).
//
// This source is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING
// OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A PARTICULAR PURPOSE.
// Please see the CERN-OHL-P v2 for applicable conditions.


//-----------------------------------------------------------------------------
// Title         : CRC-32 Step over Byte Lanes Testbench
//-----------------------------------------------------------------------------
// Description :
// Testbench of crc32_lanes at 1, 2, 4 and 8 lanes. Each instance takes
// the two reference messages of crc32_tb ("123456789", check value
// 0xCBF43926, and the 60-byte ramp from zlib.crc32) cut into beats of
// its width, the last beat short whenever the length is not a multiple
// of it. Then random messages of every length from 0 to 40 bytes go
// through the same cut and are compared with a bit-serial CRC written
// in the bench; the lanes past the last one kept carry random bytes,
// which must not reach the result. A beat with no lane kept must
// return crc_in.

`timescale 1 ns / 100 ps

module crc32_lanes_tb;

    localparam logic [31:0] CRC32_CHECK = 32'hCBF43926; // crc32("123456789")
    localparam logic [31:0] CRC32_RAMP  = 32'hB0EC7FEE; // crc32(bytes 0..59)

    integer errors = 0;
    integer done = 0;

    // Bit-serial reference, one byte, LSB first
    function automatic logic [31:0] crc_byte(input logic [31:0] crc, input logic [7:0] b);
        logic [31:0] c;
        c = crc;
        for (int i = 0; i < 8; i++) begin
            c = (c[0] ^ b[i]) ? (c >> 1) ^ 32'hEDB88320 : c >> 1;
        end
        return c;
    endfunction

    genvar g;
    generate
        for (g = 0; g < 4; g++) begin : gen_lanes
            localparam int L = 1 << g;

            logic [31:0]    crc_in;
            logic [8*L-1:0] data;
            logic [L-1:0]   keep;
            logic [31:0]    crc_out;

            logic [7:0]     msg [0:63];

            crc32_lanes
            #(
                .LANES (L)
            )
            crc32_lanes_inst
            (
                .crc_in  (crc_in),
                .data    (data),
                .keep    (keep),
                .crc_out (crc_out)
            );

            // msg[0..len-1] through the instance, L bytes a beat
            task automatic run_msg(input integer len, output logic [31:0] crc);
                integer held;
                crc = 32'hFFFFFFFF;
                for (int pos = 0; pos < len; pos += L) begin
                    held = (len - pos < L) ? len - pos : L;
                    for (int l = 0; l < L; l++) begin
                        data[8*l +: 8] = l < held ? msg[pos + l] : 8'($urandom);
                        keep[l]        = l < held;
                    end
                    crc_in = crc;
                    #1;
                    crc = crc_out;
                end
            endtask

            initial begin : run_vectors
                logic [31:0] c;
                logic [31:0] r;
                #100;

                for (int i = 0; i < 9; i++) msg[i] = 8'h31 + 8'(i);
                run_msg(9, c);
                if (~c !== CRC32_CHECK) begin
                    errors = errors + 1;
                    $error("%0d lanes: check message gave %08x, expected %08x",
                           L, ~c, CRC32_CHECK);
                end

                for (int i = 0; i < 60; i++) msg[i] = 8'(i);
                run_msg(60, c);
                if (~c !== CRC32_RAMP) begin
                    errors = errors + 1;
                    $error("%0d lanes: ramp message gave %08x, expected %08x",
                           L, ~c, CRC32_RAMP);
                end

                for (int len = 0; len <= 40; len++) begin
                    for (int t = 0; t < 20; t++) begin
                        r = 32'hFFFFFFFF;
                        for (int i = 0; i < len; i++) begin
                            msg[i] = 8'($urandom);
                            r = crc_byte(r, msg[i]);
                        end
                        run_msg(len, c);
                        if (c !== r) begin
                            errors = errors + 1;
                            $error("%0d lanes: %0d random bytes gave %08x, expected %08x",
                                   L, len, c, r);
                        end
                    end
                end

                // No lane kept: the register value passes unchanged
                for (int t = 0; t < 20; t++) begin
                    crc_in = $urandom;
                    data   = (8*L)'({$urandom, $urandom});
                    keep   = '0;
                    #1;
                    if (crc_out !== crc_in) begin
                        errors = errors + 1;
                        $error("%0d lanes: empty beat gave %08x from %08x", L, crc_out, crc_in);
                    end
                end

                done = done + 1;
            end
        end
    endgenerate

    initial begin
        #100000;
        if (done != 4) begin
            errors = errors + 1;
            $error("only %0d of 4 instances finished", done);
        end
        if (errors == 0)
          $display("crc32_lanes_tb: ALL TESTS PASSED");
        else
          $display("crc32_lanes_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule
