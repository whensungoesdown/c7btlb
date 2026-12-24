# c7btlb — 32-entry TLB for cpu7b (ITLB / DTLB)

`c7btlb` is the translation lookaside buffer of the cpu7b LA32R core. The
same module is instantiated twice:

| Instance | Parent | Searched by | Instance line |
|---|---|---|---|
| `u_itlb` | `c7bifu` | instruction fetch (`pf_vaddr_q`) and TLBSRCH | `c7bifu/rtl/c7bifu.v:434` |
| `u_dtlb` | `c7blsu` | load/store (`lsu_addr_ls1`, result used in LS2) and TLBSRCH | `c7blsu/rtl/c7blsu.v:452` |

The two instances are not kept coherent by hardware. Software selects which
one a TLBWR / TLBFILL / TLBRD / TLBSRCH acts on through the
non-architectural bit `TLBIDX.I_D` (bit 16, 0 = ITLB, 1 = DTLB). INVTLB has
no index and invalidates matching entries in both TLBs, as on a unified TLB.

The module has four ports:

- **Search port** — one request per cycle; the result is available in the
  next cycle (1-cycle external latency).
- **Write port** — synchronous write of one full entry (TLBWR / TLBFILL).
- **Read port** — fully combinational read of one entry (TLBRD / TLBSRCH
  index check).
- **Invalidate port** — synchronous INVTLB, clears the `E` bit of all
  matching entries in one cycle.

## Pipeline and block diagram

The search port is split into two halves by one pipeline register placed
after the match/priority-encode logic:

- **Stage 1 (request cycle N, combinational):** compare the live
  `s_vppn` / `s_asid` inputs against all 32 entries and encode the match
  vector with `enc32`. At the rising edge at the end of cycle N the module
  captures `match_index_q[4:0]`, `match_found_q`, `s_vld_q` and
  `s_odd_page_q`.
- **Stage 2 (cycle N+1, combinational):** use the registered 5-bit index
  to read the entry array and select page 0/1 with `s_odd_page_q`.
  `s_found`, `s_index` and the five page fields are valid in cycle N+1 and
  are sampled by the callers (LSU, CSR) at the end of cycle N+1.

There is no `match_q` register and no one-hot select: the state carried
across the pipeline boundary is the 5-bit encoded index plus the hit flag
(8 flops per TLB). The external latency stays 1 cycle and back-to-back
requests are accepted every cycle.

```
  s_vld ------------------------------------------>+-------------+
  s_odd_page ------------------------------------>| s_odd_page_q|--+
  s_vppn[18:0], s_asid[9:0]                       +-------------+  |
        |                                                          |
        v                                                          |
  +---------------+   +---------------------+                     |
  | entry array   |-->| 32 x match[i]       |                        |
  | 32 x 89 bits  |   | VPPN & (ASID|G) & E |----+  |match           |
  +---------------+   +---------------------+    |                    |
        ^                      | match[31:0]      v                    |
        |                      v             +-----------+            |
        |               +-------------+      | s_vld_q   |--&--> s_found
        |               | enc32       |      +-----------+            |
        |               +-------------+            (s_found = match_found_q & s_vld_q)
        |                      | match_index_comb[4:0]
        |                      v
        |               +-------------+
        |               | match_index_q|----+----> s_index[4:0]
        |               +-------------+    |
        |               +-------------+    |
        |               | match_found_q|    |
        |               +-------------+    |
        |                                  v
        |                     +---------------------------+
        +-------------------->| entry[match_index_q]      |--> s_pfn[19:0]
          (we / w_index / w_*) | page 0/1 by s_odd_page_q  |    s_v s_d s_mat s_plv
          (inv_en / inv_op / ...) +-----------------------+

  entry array[r_index] (combinational) ----> r_vppn r_asid r_g r_ps r_e
                                             r_v0..r_ppn0 r_v1..r_ppn1
```

## Files

| File | Module | Purpose |
|---|---|---|
| `rtl/c7btlb.v` | `c7btlb` | Top: entry array, search / write / read / invalidate ports |
| `rtl/c7btlb.v` | `enc4`, `enc8`, `enc16`, `enc32` | Priority encoder tree for the match vector |
| `flist/c7btlb.flist` | | RTL file list (`rtl/c7btlb.v`) |
| `flist/sim.files` | | Simulation file list (`rtl/c7btlb.v`, `simulation/altera_mf.v`) |
| `tb/test0_top_tb.v` | `top_tb` | Unit testbench: 12 original tasks |
| `tb/c7btlb_tb_common.vh` | | Shared testbench body for test1..test5: DUT, reference model, tasks |
| `tb/test1_multihit_priority_top_tb.v` | `top_tb` | Several matching entries: lowest index must win |
| `tb/test2_invtlb_top_tb.v` | `top_tb` | INVTLB ops, reset, E=0 writes |
| `tb/test3_search_port_top_tb.v` | `top_tb` | Search timing and match rules |
| `tb/test4_random_top_tb.v` | `top_tb` | 5000 random operations per phase against the model |
| `tb/test5_page_size_top_tb.v` | `top_tb` | PS=22 (4 MB) entries — not supported, kept as a feature test |
| `simulation/run_all_tests.sh` | | Runs test0..test4, prints PASS/FAIL per test and a summary |
| `simulation/test<N>/simulate.sh` | | ModelSim/Questa flow (`vlib`/`vlog`/`vsim -c`) |

Related logic outside this directory:

| File | Role |
|---|---|
| `c7bifu/rtl/c7bifu.v` | ITLB search drive, write/inv gating, CSR return path, fetch exceptions |
| `c7blsu/rtl/c7blsu.v` | DTLB search drive, write/inv gating, CSR return path, load/store exceptions |
| `c7bexu/rtl/c7bexu.v` | Decode of TLB ops into `*_vld_e` strobes, INVTLB operands |
| `c7bexu/rtl/random.v` | 5-bit free-running counter used as the TLBFILL index |
| `c7bcsr/rtl/c7bcsr.v` | TLBIDX (NE/PS/I_D/INDEX), TLBRD and TLBSRCH update |

## Entry format

Each of the 32 entries is held in separate register arrays (`rtl/c7btlb.v`):

| Group | Field | Width | Description |
|---|---|---|---|
| HI | `E` | 1 | Entry exists. Only field cleared by reset and INVTLB |
| HI | `ASID` | 10 | Address space ID |
| HI | `G` | 1 | Global: ignore ASID on match |
| HI | `PS` | 6 | Page size. Stored and returned on read; not used by match or INVTLB |
| HI | `VPPN` | 19 | VA[31:13], one virtual page pair (even/odd 4 KB page) |
| LO0 | `V0`, `D0` | 1, 1 | Valid, dirty of even page |
| LO0 | `PLV0`, `MAT0` | 2, 2 | Privilege level, memory access type of even page |
| LO0 | `PPN0` | 20 | Physical page number of even page |
| LO1 | `V1`, `D1`, `PLV1`, `MAT1`, `PPN1` | 1, 1, 2, 2, 20 | Same for odd page |

Total: 37 bits HI + 2 x 26 bits LO = 89 bits per entry.

## Search port

### Request and pipeline register

There are no registered search inputs inside `c7btlb`. The comparator array
and `enc32` see the live inputs in the request cycle; the callers present
them from their own registers (`lsu_addr_ls1`, `pf_vaddr_q`, or the CSR
TLBEHI/ASID mux for TLBSRCH).

```
match[i] = (s_vppn == tlb_vppn[i])
         & ((s_asid == tlb_asid[i][9:0]) | tlb_g[i])
         & tlb_e[i];

wire [4:0] match_index_comb;
enc32 u_enc32 (.in(match), .out(match_index_comb));
wire match_found_comb = |match;

always @(posedge clk or negedge resetn) begin
   if (!resetn) begin
      match_index_q <= 5'b0;
      match_found_q <= 1'b0;
      s_vld_q       <= 1'b0;
      s_odd_page_q  <= 1'b0;
   end else begin
      match_index_q <= match_index_comb;
      match_found_q <= match_found_comb;
      s_vld_q       <= s_vld;
      s_odd_page_q  <= s_odd_page;
   end
end

wire [4:0] match_index = match_index_q;
```

All four registers update every cycle regardless of `s_vld`. A request
asserted during cycle N therefore produces its outputs combinationally in
cycle N+1, sampled by downstream registers at the N+1 -> N+2 edge.

```
cycle               N (request)        N+1 (result)       N+2
s_vld               1                  0 (or next req)
s_vppn/odd/asid     VA (live)          -
match[]/enc32       comb from VA       -
match_index_q       old                idx(R)             next
match_found_q       old                hit(R)             next
s_vld_q             old                1                  0
s_odd_page_q        old                odd(R)             next
s_found             -                  hit(R)             0
s_index, s_pfn,     -                  data(R)            next
s_v/d/mat/plv
caller res_vld      -                  1                  0
```

### Match rule

- Compare is always on the full 19-bit VPPN, i.e. a fixed 4 KB page size
  (8 KB pair). `tlb_ps` is never read by the search path, so entries written
  with any other PS are matched as 4 KB pairs.
- The page `V` bit is not part of match. An entry with `E=1` but `V=0`
  gives `s_found=1, s_v=0`, which the callers turn into PIF/PIL/PIS.

### Priority encoder

`enc32` is built as a tree `enc32 -> 2 x enc16 -> 2 x enc8 -> 2 x enc4`.
`enc4` encodes the lowest set bit exactly (`idx[0] = ~in[0] & (in[1] | (~in[2] & in[3]))`,
`idx[1] = ~in[0] & ~in[1] & (in[2] | in[3])`), so multiple matches return
the lowest matching index. When `match == 0`, `match_index_comb = 0`.

### Odd / even page select

`s_odd_page_q` (VA[12], captured with the request) selects LO1 vs LO0 of
entry `match_index_q` for `s_v`, `s_d`, `s_mat`, `s_plv` and `s_pfn`.
`s_odd_page` does not affect `s_found` or `s_index`.

```verilog
wire sel_v         = s_odd_page_q ? tlb_v1  [match_index] : tlb_v0  [match_index];
wire sel_d         = s_odd_page_q ? tlb_d1  [match_index] : tlb_d0  [match_index];
wire [1:0] sel_mat = s_odd_page_q ? tlb_mat1[match_index] : tlb_mat0[match_index];
wire [1:0] sel_plv = s_odd_page_q ? tlb_plv1[match_index] : tlb_plv0[match_index];
wire [19:0] sel_ppn= s_odd_page_q ? tlb_ppn1[match_index] : tlb_ppn0[match_index];
```

### Output qualification

| Output | Expression | Qualified by `s_vld_q` | Notes |
|---|---|---|---|
| `s_found` | `match_found_q & s_vld_q` | yes | Hit only when the previous cycle had `s_vld = 1` |
| `s_index` | `match_index_q` | no | Lowest matching index; 0 on a miss |
| `s_pfn`, `s_v`, `s_d`, `s_mat`, `s_plv` | entry `match_index_q`, page `s_odd_page_q` | no | Unqualified; on a miss they show entry 0's selected page |

Because the match is evaluated even when `s_vld = 0`, a cycle with no
request can still capture an index if the idle `s_vppn`/`s_asid` happen to
match an entry; `s_found` remains 0 because `s_vld_q = 0`. Callers must
gate all result fields with `s_found` and with their own registered request
valid. There is no `s_ps` output, and `s_mat` is not consumed by either
caller in the search path.

## Write port (TLBWR / TLBFILL)

When `we = 1` and `inv_en = 0`, all 15 fields of entry `w_index` are written
on the rising edge. INVTLB has priority if both are asserted in the same
cycle. The EXU strobes cannot overlap since they are decoded from a single
`tlb_op_e`.

Caller-side drive (identical in IFU and LSU):

| Port | Source |
|---|---|
| `we` | ITLB: `(tlbfill_vld_e \| tlbwr_vld_e) & ~TLBIDX.I_D`; DTLB: same `& TLBIDX.I_D` |
| `w_index` | TLBFILL: `random_tlb_index`; TLBWR: `TLBIDX.INDEX` |
| `w_vppn` | `TLBEHI.VPPN` |
| `w_asid` | `ASID.ASID` |
| `w_g` | `TLBELO0.G & TLBELO1.G` |
| `w_ps` | `TLBIDX.PS` |
| `w_e` | `CSR.tlbrefill_ctx ? 1 : ~TLBIDX.NE` |
| `w_v0..w_ppn0`, `w_v1..w_ppn1` | `TLBELO0`, `TLBELO1` fields |

- `tlbrefill_ctx` is `ESTAT.Ecode == 6'h3f`.
- The TLBFILL index comes from `random.v`, a 5-bit counter that increments
  every cycle from reset.
- EXU mapping:

| Instruction | EXU strobe | `tlb_op_e` code |
|---|---|---|
| TLBSRCH | `tlbsrch_vld_e` | `LTLB_TLBP` (4'b0010) |
| TLBRD   | `tlbrd_vld_e`   | `LTLB_TLBR` (4'b0011) |
| TLBWR   | `tlbwr_vld_e`   | `LTLB_TLBWI` (4'b0100) |
| TLBFILL | `tlbfill_vld_e` | `LTLB_TLBWR` (4'b0101) |
| INVTLB  | `invtlb_vld_e`  | `LTLB_INVTLB` (4'b1100) |

## Read port (TLBRD)

`r_*` are combinational reads of entry `r_index`. Both instances are driven
with `r_index = TLBIDX.INDEX`. In the TLBRD E cycle (`tlbrd_vld_e`) the CSR
block selects ITLB or DTLB data by `TLBIDX.I_D` and loads TLBEHI, TLBELO0/1,
ASID and TLBIDX.PS/NE on the next edge.

- `r_e` is not wired straight to the CSR. It feeds `tlbidx_e`, and the
  caller returns `itlb_csr_tlbidx_e` / `dtlb_csr_tlbidx_e = tlbsrch_vld_m ? s_found : r_e`,
  so the same CSR input serves both TLBRD and TLBSRCH.
- `TLBIDX.NE <= ~E` of the selected TLB.
- When `E = 0`, VPPN / ELO0 / ELO1 / ASID data are forced to 0 by the CSR.
  PS is loaded from the entry without this clearing.
- `r_g` returns the single stored G bit, which the CSR writes into both
  TLBELO0.G and TLBELO1.G.

## Invalidate port (INVTLB)

`inv_en` triggers a one-cycle, all-entry parallel operation on the next
edge. Only `tlb_e` is cleared; other fields are kept.

| `inv_op` | Entries with `E` cleared |
|---|---|
| 0 | all |
| 1 | all (same as 0) |
| 2 | `G = 1` |
| 3 | `G = 0` |
| 4 | `G = 0` and `ASID == inv_asid` |
| 5 | `G = 0` and `ASID == inv_asid` and `VPPN == inv_vppn` |
| 6 | (`G = 1` or `ASID == inv_asid`) and `VPPN == inv_vppn` |
| 7..31 | none (no operation) |

- Operands from EXU: `inv_op = rd`, `inv_asid = rj[9:0]`,
  `inv_vppn = rk[31:13]`. VPPN compare is full 19 bits (4 KB page pair),
  independent of the entry's PS.
- The decoder flags INVTLB with `rd > 6` as an illegal instruction.
- `inv_en` is not gated by `TLBIDX.I_D`: both the ITLB and the DTLB get
  `invtlb_vld_e`, so one INVTLB invalidates matching entries in both TLBs.
  A single INVTLB on a unified TLB view must not leave a stale entry in the
  other TLB (for example after a copy-on-write page flush).

## ITLB vs DTLB selection (TLBIDX.I_D)

| Operation | ITLB (`I_D = 0`) | DTLB (`I_D = 1`) |
|---|---|---|
| TLBWR / TLBFILL | written | written |
| INVTLB | both invalidated, `I_D` ignored | both invalidated, `I_D` ignored |
| TLBRD | both read; CSR takes ITLB data | both read; CSR takes DTLB data |
| TLBSRCH | both searched; CSR takes ITLB result | both searched; CSR takes DTLB result |

For write only the selected TLB is modified; INVTLB modifies both. For read
and search both instances see the request and the selection happens in
`c7bcsr.v`. `I_D` is writable only by CSR write; TLBRD/TLBSRCH do not change
it.

## TLBSRCH and the shared search port

There is no separate search port for TLBSRCH. Each caller muxes it onto the
fetch / LSU port:

```
s_vld  = tlb_s_vld | exu_*tlb_tlbsrch_vld_e
s_vppn = tlbsrch_vld_e ? TLBEHI.VPPN : VA[31:13]
s_asid = ASID.ASID  (ITLB uses tlb_s_asid = csr_itlb_asid_asid;
                     LSU muxes between csr_dtlb_asid_asid and tlb_s_asid)
s_odd_page = VA[12] of the fetch / LSU address
```

- `s_odd_page` is not switched for TLBSRCH; it only affects the page data
  outputs, which TLBSRCH does not use.
- The TLB itself does no arbitration. If a fetch/LSU request and a TLBSRCH
  are presented in the same cycle, TLBSRCH wins the VPPN mux and the caller's
  registered valid (`tlb_res_vld`, `tlb_res_vld_ls2`) would observe the
  TLBSRCH result. Avoiding this relies on pipeline stalls outside the TLB:
  `stall_iq` includes `ifu_exu_tlb_vld_d`, and the EXU stalls on `tlb_vld_e`
  to let TLBSRCH take the TLB search port.
- The result is taken one cycle later with `tlbsrch_vld_m`, a register of
  `tlbsrch_vld_e` (generated locally in `c7bifu` for the ITLB and supplied by
  the EXU for the DTLB). The CSR loads `TLBIDX.NE <= ~s_found` always, and
  `TLBIDX.INDEX <= s_index` only on a hit.

## Timelines

All signals are sampled at the rising edge at the end of the cycle shown.
`R` = result of the request in that cycle.

### Search

```
cycle            N            N+1            N+2
                 request      result
s_vld            1            0 (or next)
s_vppn/odd/asid  VA (live)
match[]/enc32    comb
match_index_q    old          R
s_vld_q          old          1              0
s_odd_page_q     old          page
s_found          -            hit(R)         0
s_index, s_pfn,  -            R              next result
s_v/d/mat/plv
caller res_vld   -            1              0
```

Back-to-back requests are accepted every cycle; request N+1 produces its
result in N+2.

### Write then search

```
cycle            N               N+1                N+2
EXU              TLBWR (E)
we, w_index=k    1               0
tlb[k]           old             new (edge N/N+1)

search req N-1   result N: old entry (match and fields both old)
search req N     result N+1: match from old entry, fields from new entry
                            (same-cycle write/search is undefined)
search req N+1   result N+2: new entry
```

Because match/enc32 sample the pre-edge array state in the request cycle
while the data mux reads the post-edge arrays in the result cycle, a search
requested in the same cycle as a write produces a mixture of old match and
new fields. Software must not rely on that cycle; the next cycle's search
sees the new entry consistently.

### INVTLB

```
cycle            N                 N+1
EXU              INVTLB op (E)
inv_en           1                 0
tlb_e[matching]  1, fields intact  0 (edge N/N+1)

search req N-1   result N: old hit (match and fields both old)
search req N     result N+1: old match, entry now E=0 (undefined mix)
search req N+1   result N+2: miss (match sees E=0)
```

As with a write, a search in the same cycle as INVTLB is undefined; a search
in the following cycle misses cleanly.

### TLBSRCH

```
cycle            N (E)                    N+1 (M)                    N+2
tlbsrch_vld_e    1                        0
s_vld            1 (OR fetch/LSU)
s_vppn           TLBEHI.VPPN
match_index_q    old                      s_index
match_found_q    old                      hit
s_vld_q          old                      1
tlbsrch_vld_m    0                        1
s_found/s_index  -                        result
*_csr_tlbidx_e   r_e                      s_found (mux)
TLBIDX.NE        old                      old                        ~s_found
TLBIDX.INDEX     old                      old                        s_index if hit
```

### TLBRD (for reference)

```
cycle            N (E)                     N+1
tlbrd_vld_e      1
r_index          TLBIDX.INDEX
r_*              entry[INDEX] (comb.)
TLBEHI/ELO/ASID  old                       entry data (0 if E=0), PS, NE
```

## Handling the 1-cycle result latency (callers)

The TLB returns results one cycle after the request and does not hold them
inside the module. A caller must therefore:

1. Register its own copy of the request valid and use it to qualify all
   result-based decisions. IFU: `tlb_res_vld <= tlb_s_vld`; LSU:
   `tlb_res_vld_ls2 <= tlb_s_vld_ls1`. TLBR / PIx / PPI / PME exceptions
   are all `res_vld & ...`.
2. Treat `s_pfn`, `s_v`, `s_d`, `s_plv`, `s_mat` as meaningful only when
   `s_found` is high; they are not qualified inside the TLB.
3. Keep the page offset VA[11:0] available in the result cycle; the
   physical address is `{s_pfn, VA[11:0]}` built by the caller (IFU:
   `pf2_phyaddr`; LSU: `lsu_paddr_ls2`).
4. Not rely on `s_found` alone to identify its own request, since a TLBSRCH
   in the previous cycle also raises `s_vld_q`.

The fetch-side handling, including the `flush_dly1` / `tlbsrch_vld_m`
qualification of fetch exceptions, is described in `../c7bifu/README.md`
("ITLB timing").

## Limitations

| Item | Detail |
|---|---|
| Only 4 KB page pairs are matched | `PS` is stored and read back but unused by search and INVTLB; test5_page_size (PS=22) still fails |
| Result fields not qualified | `s_index` and `s_pfn`/`s_v`/`s_d`/`s_mat`/`s_plv` are unqualified; on a miss the fields show entry 0's selected page |
| Same-cycle write/INVTLB and search | Match comes from the pre-edge entry state, fields from the post-edge state; the result is undefined |
| Reset coverage | Reset clears only `E` and the pipeline registers; other entry fields are X until written (`r_*` fields and idle outputs can be X) |
| Separate ITLB/DTLB | Software must write each via `TLBIDX.I_D`; INVTLB acts on both |
| `test_tlb_*` debug arrays | Mirror the entry arrays for simulation visibility only |
| No `s_ps` output | Callers read PS via the read port / CSR path |

## Tests

Run all supported tests with `simulation/run_all_tests.sh`, or one test with
`./simulate.sh` in its directory (`./viewwave.sh` opens the waveform).
Tests 1..5 compare the DUT with a reference model of the LA32R TLB rules
(`tb/c7btlb_tb_common.vh`), drive inputs and sample outputs on the falling
clock edge, and print `TEST SUMMARY: ALL PASS` or the number of failed
checks.

| Test | Checks | Result with the current RTL |
|---|---|---|
| `test0` | 12 unit tasks: reset, write/search, miss, ASID, G, priority, odd page, read port, INVTLB op 0/4/5, reset after INVTLB | PASS |
| `test1_multihit_priority` | Several matching entries: every set inside one group of 4, every pair of entries, V=0 refill entry plus valid entry for the same page | PASS |
| `test2_invtlb` | INVTLB op 0..6 with several arguments, reserved ops, reset, E=0 writes; every entry checked through the read port | PASS |
| `test3_search_port` | Result latency, back-to-back searches, write / INVTLB in the request cycle (undefined, only next-cycle semantics checked), V=0 and E=0 entries, odd/even fields, ASID, G, all VPPN bits | PASS |
| `test4_random` | 5000 random operations per phase against the model; phase A without, phase B with duplicate entries (`+seed=<n>`) | PASS |
| `test5_page_size` | PS=22 (4 MB) entries | FAIL (not supported; excluded from `run_all_tests.sh`) |

`test1` and `test4` were written to expose the old `enc4` priority bug
(OR-based index); with the exact lowest-index `enc4` in the current RTL they
pass.

## Interface summary

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk` | in | 1 | Clock |
| `resetn` | in | 1 | Async active-low reset; clears `tlb_e[*]`, `match_index_q`, `match_found_q`, `s_vld_q`, `s_odd_page_q` |
| `s_vld` | in | 1 | Search request valid (captured into `s_vld_q`) |
| `s_vppn` | in | 19 | VA[31:13] to search (combinational, compared in request cycle) |
| `s_odd_page` | in | 1 | VA[12], selects page 1 data (captured into `s_odd_page_q`) |
| `s_asid` | in | 10 | ASID to match |
| `s_found` | out | 1 | Hit, cycle after request; `match_found_q & s_vld_q` |
| `s_index` | out | 5 | Index of hit entry from `enc32` (0 on miss) |
| `s_pfn` | out | 20 | PPN of selected page (unqualified) |
| `s_d` | out | 1 | Dirty of selected page (unqualified) |
| `s_v` | out | 1 | Valid of selected page (unqualified) |
| `s_mat` | out | 2 | MAT of selected page (unqualified) |
| `s_plv` | out | 2 | PLV of selected page (unqualified) |
| `we` | in | 1 | Write enable (ignored when `inv_en = 1`) |
| `w_index` | in | 5 | Entry to write |
| `w_vppn` | in | 19 | VPPN |
| `w_asid` | in | 10 | ASID |
| `w_g` | in | 1 | Global |
| `w_ps` | in | 6 | Page size (stored only) |
| `w_e` | in | 1 | Exists |
| `w_v0`, `w_d0` | in | 1, 1 | Page 0 valid, dirty |
| `w_mat0`, `w_plv0` | in | 2, 2 | Page 0 MAT, PLV |
| `w_ppn0` | in | 20 | Page 0 PPN |
| `w_v1`, `w_d1` | in | 1, 1 | Page 1 valid, dirty |
| `w_mat1`, `w_plv1` | in | 2, 2 | Page 1 MAT, PLV |
| `w_ppn1` | in | 20 | Page 1 PPN |
| `r_index` | in | 5 | Entry to read (combinational) |
| `r_vppn`, `r_asid`, `r_g`, `r_ps`, `r_e` | out | 19, 10, 1, 6, 1 | HI fields of entry `r_index` |
| `r_v0`, `r_d0`, `r_mat0`, `r_plv0`, `r_ppn0` | out | 1, 1, 2, 2, 20 | Page 0 fields |
| `r_v1`, `r_d1`, `r_mat1`, `r_plv1`, `r_ppn1` | out | 1, 1, 2, 2, 20 | Page 1 fields |
| `inv_en` | in | 1 | INVTLB enable (priority over `we`) |
| `inv_op` | in | 5 | INVTLB op, 0..6 implemented |
| `inv_asid` | in | 10 | ASID operand (ops 4, 5, 6) |
| `inv_vppn` | in | 19 | VA[31:13] operand (ops 5, 6) |

## Synthesis and timing notes

The pipeline register is deliberately placed after `enc32` rather than
after the 32-bit comparator array (`match_q`) or at the search inputs. With
`match_q`, the second stage contained an extra `enc32` and a 5-bit index
with fanout ~270 into the data mux; moving `enc32` into stage 1 reduces the
register state from 34 flops per TLB (`match_q[31:0]`, `s_vld_q`,
`s_odd_page_q`) to 8 (`match_index_q[4:0]`, `match_found_q`, `s_vld_q`,
`s_odd_page_q`) and shortens the second-stage path.

Measured on the SoC2 build (Altera EP4CE30F23C8, Quartus II 13.1,
Slow 1200 mV 85 °C):

| Build | Clock | Worst setup slack | TNS | LEs |
|---|---|---|---|---|
| Current RTL (enc32 before register) | 50 MHz (`clk`, 20 ns) | −1.926 ns (SRAM M9K -> crossbar -> ALU) | −97.322 ns | 27,114 (94 %) |
| `match_q` baseline (c1e44ad) | 50 MHz (`clk`, 20 ns) | −2.125 ns (DTLB `match_q[2]` -> `rd_data_w`) | −246.466 ns | 27,173 (94 %) |
| 16-entry `match_q` experiment | 50 MHz (`clk`, 20 ns) | −1.550 ns (SRAM M9K -> crossbar -> ALU) | −78.825 ns | 22,084 (77 %) |
| Current RTL (enc32 before register) | 75 MHz (PLL `clk[1]`, 13.333 ns) | −8.809 ns (sd_rdbuf/SRAM -> EXU) | −17,438.7 ns | 27,121 (94 %) |
| Byte-split one-hot experiment | 75 MHz (PLL `clk[1]`, 13.333 ns) | −7.242 ns | −9,799.8 ns | 27,067 (94 %) |

Notes on the 50 MHz current build:

- DTLB worst path from TLB registers: −1.306 ns (`s_odd_page_q` ->
  `alu_res_m_reg[0]`); from `match_index_q`: −0.941 ns (21.26 ns data).
- Stage 1 (compare + `enc32`): DTLB +0.672 ns, ITLB −0.201 ns.
- ITLB stage 2: +1.424 ns.

Notes on the 75 MHz current build:

- DTLB stage 1: −5.127 ns (18.39 ns data, 11 levels); DTLB stage 2:
  −8.026 ns (21.20 ns data, 23 levels, `match_index_q[1]` fanout 271).
- ITLB stage 1: −4.854 ns; ITLB stage 2: −4.446 ns.
- The overall worst path is outside the TLB: `sd_rdbuf` / `sram` M9K ->
  crossbar -> LSU -> bypass -> E-stage address/ALE -> flush/PIC -> EXU.

The 16-entry experiment was run on the `match_q` baseline (entries 0..15
only, `match_q` and `enc32` logic unchanged); it cut 5,089 LEs and improved
the 50 MHz worst slack to −1.550 ns, after which the SRAM -> ALU path became
the limit. The one-hot variant split the 32-bit priority mask into four
8-bit `b & (~b + 1)` groups with a 32 -> 16 -> 4 -> 1 AND-OR merge; it was
measured in scratch builds only and is not the current RTL.

After the later EXU zero-latency restructuring and the BIU R-channel
register slice, the 50 MHz SoC2 build with the committed cpu7b RTL (no
duplicated BRU/ALU bypass copies, no `keep`) closes timing: worst setup
slack +0.441 ns, TNS 0.000 ns, 27,203 LEs (94 %), 22,164 combinational
functions (77 %), 13,790 registers.  The worst path starts at the DTLB
`match_index_q[3]` and runs through `s_d` page mux -> `tlb_exc_ls2` ->
`stb_push_ls2` -> `rd_data_m[0]` -> shared `mux_rs1_data` (fanout 86)
-> ALU leading-counter/add chain -> `alu_res_m_reg[3]` (23 logic levels,
19.925 ns data delay); the SRAM -> crossbar -> LSU -> bypass -> ALU/BRU
paths are no longer in the failing set.  The earlier +0.895 ns build
included the experimental BRU/ALU bypass copies and `(* keep *)`; the
committed RTL keeps neither and still closes timing.  Fit-to-fit
placement variance is on the order of 0.6 ns (an earlier scratch fit of
the same RTL landed at −0.163 ns on a TLB/SC/BRU path), so re-fitting
should be re-checked.
