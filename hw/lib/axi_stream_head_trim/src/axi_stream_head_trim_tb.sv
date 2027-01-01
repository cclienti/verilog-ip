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
// Title         : AXI Stream Head Trim Testbench
//-----------------------------------------------------------------------------
// Description :
// Testbench of axi_stream_head_trim against a model of the frames, a
// lane at a time, for four shapes of beat: 8, 4 and 3 lanes of a byte
// and 2 lanes of 16 bits.
//
// A first pass sends every frame length from one lane to three beats
// with every offset. The rest is random and runs NB_ROUNDS times, each
// round from its own seed: lengths up to six beats, one frame in
// sixteen up to forty, under the four mixes of an input with or
// without gaps and an output slow or always ready. Each output frame must be the input frame without its first
// s_offset lanes:
// same lanes, same length, tlast on the right beat, tkeep full before
// it and a run from lane 0 on it. tuser, two bits drawn per input
// beat, must come out as the OR of the beats each output beat takes
// lanes from. A frame of s_offset lanes or fewer must
// leave nothing.
//
// tkeep on a beat that is not the last and s_offset on a beat that is
// not the first carry random values: neither may be read. A stalled
// output beat must not change. With the output ready and the input
// without a gap, a frame must leave without a gap, and the input must
// never wait.
//
// Now and then the reset falls in the middle of a frame, or right
// after its last beat while the output may still hold some of it: what
// is left of that frame must be gone and the next one come out whole.
//
// The run is the same on every simulator and every time. +seed=<n> on
// the simulator's command line draws another one.

`timescale 1 ns / 100 ps

module axi_stream_head_trim_tb;

    localparam int NB_CFG    = 4;
    localparam int NB_ROUNDS = 4;
    localparam int NB_RANDOM = 600;  // frames of a round, a quarter per mix

    integer errors = 0;
    integer done   = 0;
    integer base_seed;

    initial begin
        if (!$value$plusargs("seed=%d", base_seed)) base_seed = 1;
    end

    // One step of a 32-bit xorshift generator
    function automatic logic [31:0] xorshift(input logic [31:0] x);
        logic [31:0] y;
        y = x;
        y = y ^ (y << 13);
        y = y ^ (y >> 17);
        y = y ^ (y << 5);
        return y;
    endfunction

    // A generator state that is never zero, from a seed and a stream number
    function automatic logic [31:0] seed_of(input integer seed, input integer stream);
        return ((32'(seed) * 32'd2654435761) ^ (32'(stream) * 32'h9E3779B9)) | 32'h1;
    endfunction

    //----------------------------------------------------------------
    // Clock and reset generation
    //----------------------------------------------------------------
    logic clock;
    logic sreset;

    initial begin
        clock       = 0;
        sreset      = 1;
        #40 sreset  = 0;
    end

    always
        #10 clock = !clock;

    genvar g;
    generate
        for (g = 0; g < NB_CFG; g++) begin : gen_cfg
            // Lanes of a beat and bits of a lane
            localparam int L = g == 0 ? 8 : g == 1 ? 4 : g == 2 ? 2 : 3;
            localparam int W = g == 2 ? 16 : 8;

            localparam int OFF_W     = $clog2(L);
            localparam int MAX_IN    = 40 * L;           // lanes of an input frame
            localparam int MAX_OUT   = MAX_IN + L;       // lanes of an output frame
            localparam int NB_FRAMES = 3 * L * L + NB_ROUNDS * NB_RANDOM;

            logic [OFF_W-1:0] s_offset;
            logic [L*W-1:0]   s_tdata;
            logic [L-1:0]     s_tkeep;
            logic [1:0]       s_tuser;
            logic             s_tvalid;
            logic             s_tlast;
            logic             s_tready;
            logic [L*W-1:0]   m_tdata;
            logic [L-1:0]     m_tkeep;
            logic [1:0]       m_tuser;
            logic             m_tvalid;
            logic             m_tlast;
            logic             m_tready;
            logic             ready_always;
            logic             full_rate;    // no gap in the input, output ready
            logic             cfg_reset;    // reset of this instance alone
            logic             rst;
            logic             aborting;     // a frame the reset will cut is under way

            assign rst = sreset || cfg_reset;

            // Stimulus generator, drawn from by the sequence alone
            logic [31:0] rng_s;

            function automatic logic [31:0] rnd();
                rng_s = xorshift(rng_s);
                return rng_s;
            endfunction

            function automatic integer rnd_range(input integer lo, input integer hi);
                return lo + integer'(rnd() % 32'(hi - lo + 1));
            endfunction

            axi_stream_head_trim
            #(
                .DATA_WIDTH (L * W),
                .KEEP_WIDTH (L),
                .USER_WIDTH (2)
            )
            dut
            (
                .clock        (clock),
                .sreset       (rst),
                .s_offset     (s_offset),
                .s_axi_tdata  (s_tdata),
                .s_axi_tkeep  (s_tkeep),
                .s_axi_tuser  (s_tuser),
                .s_axi_tvalid (s_tvalid),
                .s_axi_tlast  (s_tlast),
                .s_axi_tready (s_tready),
                .m_axi_tdata  (m_tdata),
                .m_axi_tkeep  (m_tkeep),
                .m_axi_tuser  (m_tuser),
                .m_axi_tvalid (m_tvalid),
                .m_axi_tlast  (m_tlast),
                .m_axi_tready (m_tready)
            );

            // Output ready, from a generator of its own
            logic [31:0] rng_r = '0;

            always @(posedge clock) begin
                if (sreset) begin
                    m_tready <= 1'b0;
                end
                else begin
                    rng_r = (rng_r == '0) ? seed_of(base_seed, 2*g + 2) : xorshift(rng_r);
                    m_tready <= ready_always || rng_r % 3 != 0;
                end
            end

            //--------------------------------------------------------
            // Model: the output frames expected, a lane at a time,
            // each lane with the tuser of the input beat it came in
            //--------------------------------------------------------
            logic [W-1:0] exp_lane [0:NB_FRAMES*MAX_OUT-1];
            logic [1:0]   exp_user [0:NB_FRAMES*MAX_OUT-1];
            integer       exp_len  [0:NB_FRAMES-1];
            integer       expected = 0;
            integer       checked = 0;
            integer       nb_stalls = 0;  // input cycles lost at full rate
            integer       nb_extra = 0;   // frames the model gives a beat more
            integer       nb_fewer = 0;   // frames the model gives a beat less
            integer       nb_runts = 0;
            integer       nb_aborts = 0;

            //--------------------------------------------------------
            // Driver
            //--------------------------------------------------------
            // One frame of len lanes with offset k; gaps lets the
            // input pause between beats. With cut at zero the whole
            // frame goes and the model expects it; otherwise only its
            // first cut beats go, for a frame the reset ends.
            task automatic send_frame(input integer len, input integer k, input logic gaps,
                                      input integer cut);
                logic [W-1:0] lane [0:MAX_IN-1];
                logic [1:0]   user [0:MAX_IN-1];
                logic [1:0]   u;
                integer       nbeats;
                integer       held;
                integer       out_len;

                nbeats = (len + L - 1) / L;
                for (int b = 0; b < nbeats; b++) begin
                    u = rnd_range(0, 3) == 0 ? 2'(rnd()) : 2'b00;
                    for (int l = 0; l < L; l++) begin
                        if (b*L + l < len) begin
                            lane[b*L + l] = W'(rnd());
                            user[b*L + l] = u;
                        end
                    end
                end

                if (cut == 0) begin
                    // The frame without its first k lanes, if any is left
                    out_len = len - k;
                    if (out_len <= 0) begin
                        nb_runts = nb_runts + 1;
                    end
                    else begin
                        for (int i = 0; i < out_len; i++) begin
                            exp_lane[expected*MAX_OUT + i] = lane[k + i];
                            exp_user[expected*MAX_OUT + i] = user[k + i];
                        end
                        exp_len[expected] = out_len;
                        expected = expected + 1;
                        if ((out_len + L - 1) / L < nbeats) nb_fewer = nb_fewer + 1;
                    end
                end

                for (int b = 0; b < (cut == 0 ? nbeats : cut); b++) begin
                    @(negedge clock);
                    while (gaps && rnd_range(0, 3) == 0) begin
                        s_tvalid = 1'b0;
                        @(negedge clock);
                    end
                    held     = (b == nbeats-1) ? len - b*L : L;
                    s_tvalid = 1'b1;
                    s_tlast  = b == nbeats-1;
                    s_tuser  = user[b*L];
                    // Read on the first beat only
                    s_offset = (b == 0) ? OFF_W'(k) : OFF_W'(rnd());
                    for (int l = 0; l < L; l++) begin
                        s_tdata[W*l +: W] = (l < held) ? lane[b*L + l] : W'(rnd());
                        // Read on the last beat only
                        s_tkeep[l]        = (b == nbeats-1) ? l < held : 1'(rnd());
                    end
                    #1;
                    while (s_tready !== 1'b1) begin
                        @(negedge clock);
                        #1;
                    end
                    @(posedge clock);
                end
            endtask

            // Input idle until every frame expected is out
            task automatic drain();
                integer t;
                @(negedge clock);
                s_tvalid = 1'b0;
                t = 0;
                while (checked != expected && t < 2000) begin
                    @(posedge clock);
                    t = t + 1;
                end
            endtask

            // A frame cut by the reset, after any of its beats: the
            // cycle after the last one is where a beat more is owed
            task automatic abort_frame();
                integer len;
                drain();
                aborting = 1'b1;
                len = rnd_range(L + 1, 4 * L);
                send_frame(len, rnd_range(0, L - 1), 1'b0, rnd_range(1, (len + L - 1) / L));
                @(negedge clock);
                s_tvalid  = 1'b0;
                cfg_reset = 1'b1;
                repeat (2) @(negedge clock);
                cfg_reset = 1'b0;
                aborting  = 1'b0;
                nb_aborts = nb_aborts + 1;
            endtask

            //--------------------------------------------------------
            // Monitor
            //--------------------------------------------------------
            integer         got = 0;        // lanes of the output frame so far
            integer         n;
            logic           keep_ok;
            logic [1:0]     want_user;
            logic           in_frame = 1'b0;
            logic           stalled = 1'b0;
            logic [L*W-1:0] stall_data;
            logic [L-1:0]   stall_keep;
            logic [1:0]     stall_user;
            logic           stall_last;

            always @(posedge clock) begin
                if (rst !== 1'b0) begin
                    got      = 0;
                    in_frame = 1'b0;
                    stalled  = 1'b0;
                end
                else begin
                    // A beat the output refused stays as it is
                    if (stalled && (m_tvalid !== 1'b1 || m_tdata !== stall_data
                                    || m_tkeep !== stall_keep || m_tuser !== stall_user
                                    || m_tlast !== stall_last)) begin
                        errors = errors + 1;
                        $error("cfg %0d: a stalled output beat changed", g);
                    end
                    stalled    = m_tvalid === 1'b1 && m_tready !== 1'b1;
                    stall_data = m_tdata;
                    stall_keep = m_tkeep;
                    stall_user = m_tuser;
                    stall_last = m_tlast;

                    // The input waits although the output does not
                    if (full_rate && m_tready === 1'b1 && s_tready !== 1'b1) begin
                        nb_stalls = nb_stalls + 1;
                    end

                    if (full_rate && in_frame && m_tvalid !== 1'b1) begin
                        errors = errors + 1;
                        $error("cfg %0d: a gap inside frame %0d at full rate", g, checked);
                    end
                end

                if (rst === 1'b0 && !aborting && m_tvalid === 1'b1 && m_tready === 1'b1) begin
                    in_frame = m_tlast !== 1'b1;

                    keep_ok = m_tkeep[0];
                    for (int l = 1; l < L; l++) begin
                        if (m_tkeep[l] && !m_tkeep[l-1]) keep_ok = 1'b0;
                    end
                    if (!m_tlast && m_tkeep !== {L{1'b1}}) keep_ok = 1'b0;
                    if (!keep_ok) begin
                        errors = errors + 1;
                        $error("cfg %0d frame %0d: tkeep %b, last %b", g, checked, m_tkeep, m_tlast);
                    end

                    if (checked >= expected) begin
                        errors = errors + 1;
                        $error("cfg %0d: output beat of frame %0d, which no input frame gives", g, checked);
                    end
                    else begin
                        n = 0;
                        want_user = 2'b00;
                        for (int l = 0; l < L; l++) begin
                            if (m_tkeep[l]) begin
                                if (got + n >= exp_len[checked]) begin
                                    errors = errors + 1;
                                    $error("cfg %0d frame %0d: lane %0d past its %0d lanes",
                                           g, checked, got + n, exp_len[checked]);
                                end
                                else begin
                                    if (m_tdata[W*l +: W] !== exp_lane[checked*MAX_OUT + got + n]) begin
                                        errors = errors + 1;
                                        $error("cfg %0d frame %0d lane %0d of %0d: %h, expected %h",
                                               g, checked, got + n, exp_len[checked],
                                               m_tdata[W*l +: W], exp_lane[checked*MAX_OUT + got + n]);
                                    end
                                    want_user = want_user | exp_user[checked*MAX_OUT + got + n];
                                end
                                n = n + 1;
                            end
                        end
                        if (m_tuser !== want_user) begin
                            errors = errors + 1;
                            $error("cfg %0d frame %0d lane %0d: tuser %b, expected %b",
                                   g, checked, got, m_tuser, want_user);
                        end
                        got = got + n;
                        if (m_tlast === 1'b1 && got != exp_len[checked]) begin
                            errors = errors + 1;
                            $error("cfg %0d frame %0d: %0d lanes, expected %0d",
                                   g, checked, got, exp_len[checked]);
                        end
                    end

                    if (m_tlast === 1'b1) begin
                        checked = checked + 1;
                        got     = 0;
                    end
                end
            end

            //--------------------------------------------------------
            // Sequence
            //--------------------------------------------------------
            initial begin : sequence_blk
                integer extra_ref;
                integer len;

                s_tvalid = 1'b0; s_tdata = '0; s_tkeep = '0; s_tlast = 1'b0;
                s_tuser = '0; s_offset = '0;
                ready_always = 1'b0; full_rate = 1'b0; cfg_reset = 1'b0; aborting = 1'b0;
                wait (sreset === 1'b0);
                repeat (2) @(posedge clock);
                rng_s = seed_of(base_seed, 2*g + 1);

                // Every length up to three beats, with every offset
                for (int len = 1; len <= 3 * L; len++) begin
                    for (int k = 0; k < L; k++) begin
                        send_frame(len, k, (len + k) % 2 == 0, 0);
                    end
                end

                for (int round = 0; round < NB_ROUNDS; round++) begin
                    rng_s = seed_of(base_seed + round, 2*g + 1);

                    // Gaps and a slow output, gaps alone, a slow output
                    // alone, then neither: full rate
                    for (int mix = 0; mix < 4; mix++) begin
                        drain();
                        ready_always = mix == 1 || mix == 3;
                        repeat (2) @(posedge clock);
                        full_rate = mix == 3;
                        extra_ref = nb_extra;

                        for (int f = 0; f < NB_RANDOM / 4; f++) begin
                            if (mix != 3 && f % 25 == 24) begin
                                abort_frame();
                            end
                            else begin
                                len = rnd_range(0, 15) == 0 ? rnd_range(1, MAX_IN)
                                                            : rnd_range(1, 6 * L);
                                send_frame(len, rnd_range(0, L - 1), mix < 2, 0);
                            end
                        end

                        if (mix == 3) begin
                            @(negedge clock);
                            s_tvalid = 1'b0;
                            repeat (4) @(posedge clock);
                            if (nb_stalls != nb_extra - extra_ref) begin
                                errors = errors + 1;
                                $error("cfg %0d round %0d: %0d input cycles lost at full rate, expected %0d",
                                       g, round, nb_stalls, nb_extra - extra_ref);
                            end
                            nb_stalls = 0;
                            full_rate = 1'b0;
                        end
                    end
                end

                drain();
                repeat (50) @(posedge clock);
                if (checked != expected) begin
                    errors = errors + 1;
                    $error("cfg %0d: %0d output frames of %0d", g, checked, expected);
                end
                if (nb_aborts < 60 || nb_fewer < 100 || nb_runts < L) begin
                    errors = errors + 1;
                    $error("cfg %0d: thin coverage, %0d longer, %0d shorter, %0d dropped",
                           g, nb_extra, nb_fewer, nb_runts);
                end
                done = done + 1;
            end
        end
    endgenerate

    initial begin
        wait (done == NB_CFG);
        $display("seed %0d", base_seed);
        if (errors == 0)
          $display("axi_stream_head_trim_tb: ALL TESTS PASSED");
        else
          $display("axi_stream_head_trim_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #400000000;
        errors = errors + 1;
        $error("watchdog: test sequence did not finish");
        $display("axi_stream_head_trim_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule
