# Issue #27 gate 1: offline proof of bounded slot fallback in BL1 (2026-12-19)

Read-only analysis. Nothing was written to any partition. The partitions were read with
`dd` into `/home/user/bl-scratch/` (outside git; bootloader images are never committed).
Disassembly: `objdump -D -b binary -m aarch64 bl1_a.bin` (offsets below are file offsets,
the same ones used by `issue31-bt-race-20261205/slotb-bl1-analysis-20261205.md`).

| Image | SHA-256 | Note |
|---|---|---|
| `bl1_a` (12288 B) | `f16397efe03af49e9e906f1521e7fb480849c67357281db79db1ed040467732b` | identical to `bl1_b` |
| `abl_a` (2 MiB) | `1f394ab80560dd11fc0a68fe01b520128be7e858456dd443b20afaad8038b352` | identical to `abl_b` |

Because both slot copies are bit-identical, the decision logic does not depend on which slot
is running.

## 1. Data layout used by the code

In-RAM devinfo copy at `0x2f60`; slot entries at `0x2f9c + 4*slot` with
`[+0]=retry, [+1]=flags` (matches `gs101-bootctrl`: `UNBOOTABLE=1, SUCCESSFUL=2,
ACTIVE=4, FASTBOOT_OK=8`). Helpers: `0x2b70` = UFS query "read attribute idn 0"
(`bBootLunEn`, func `0x01`, opcode `3`), `0x2b84` generic UFS query, called as
`(0x81, 4, 0, &val)` = "write attribute idn 0", `0x1124` = write devinfo back to UFS
(SCSI `WRITE(10)` opcode `0x2a` via `0x271c`).

## 2. Slot selection (`0x1c2c..0x1cc0`)

```
1c34 bl  0x2b70            ; read bBootLunEn
1c44 cmp w8,#2 ; cset eq   ; bBootLunEn==2 -> w20=1 (slot_b) else w20=0 (slot_a)
1c80..1cac                 ; if selected slot lacks FLAG_ACTIVE: set it, clear the other, write devinfo
```

## 3. Retry accounting (`0x1cc4..0x1d58`)

```
1cc8 and w9,w8,#3 ; 1cd0 cmp w9,#2 ; 1cdc b.ne 0x1cec
1ce0..1ce8                 ; flags&3==2 (successful, not unbootable): boot, NO decrement
1cf8 and w14,w8,#1         ; w14 = UNBOOTABLE
1d00 ldrb w13,[x9],#1      ; w13 = retry of selected slot
1d08 cbnz w14,0x1d14
1d0c cmp w13,#1 ; 1d10 b.hi 0x1d48         ; retry > 1  -> decrement path
1d48 mov w20,#1 ; 1d4c sub w8,w13,#1 ; 1d54 strb w8,[x11] ; 1d58 bl 0x1124 ; b 0x1e7c
                           ; retry-1 written back to devinfo BEFORE the boot continues
1d28 cmp w13,#1 ; ne ; ... 1d3c tbnz w16 ; 1d44 cbnz w15 ; fallthrough -> 0x1d48
                           ; retry == 1 (unbootable clear, other slot successful or FASTBOOT_OK set): last attempt, decrement to 0
```

So every boot of a not-yet-successful slot with `retry >= 1` consumes one retry before
control leaves BL1. Observed on the device: slot_a `retry 3 -> 2` after the single failed
12-17 attempt; the `gs101-mark-boot-successful.service` heal path exists for exactly this
reason (`successful` bit set, retries no longer consumed, see `0x1cdc`).

## 4. Fallback at retry == 0 (`0x1d60..0x1e34`)

With `retry == 0`, `UNBOOTABLE` clear and the **other** slot `SUCCESSFUL` (flags&3 == 2, the
case for slot_b):

```
1d1c..1d3c  w16 = (retry != 1) = 1  -> tbnz w16 -> 0x1d60  (not the 0x1d48 decrement path)
1d70 and w13,w12,#3 ; 1d8c cmp w13,#2 ; 1d90 b.eq 0x1dc4   ; other slot successful
1dc4 and w8,w8,w11 ; w11 = (other&3 != 2) = 0  -> w8 = 0 ; 1dd4 csel -> status 4
1ddc tbnz w8,#0,0x1c78   ; not taken
1de0..1df4  other.flags |= ACTIVE ; selected.flags &= ~ACTIVE ; bl 0x1124 (write devinfo)
1e00..1e20  w8 = 1 + (sel==a) ; call 0x2b84(0x81,4,0,&w8)  ; write bBootLunEn = other slot
1e28..1e30  mov w0,#0xb0 ; bl 0x271c                         ; request reset
```

i.e. at `retry == 0` BL1 flips the active slot in devinfo **and** writes `bBootLunEn` to the
other slot's LUN, then resets, so the next boot selects the other slot via the normal path of
section 2. If the other slot is not successful and lacks FASTBOOT_OK (`0x1e38`) BL1 does not
switch (status 5); that is not the situation here (slot_b `successful=1`).

## 5. Bound for the planned attempt

Starting state of slot_a for the attempt: `retry=3 successful=0 unbootable=0`, slot_b
`successful=1`:

| BL1 pass | slot_a retry before | action |
|---|---|---|
| 1 | 3 | `>1` decrement to 2, boot slot_a |
| 2 | 2 | decrement to 1, boot slot_a |
| 3 | 1 | decrement to 0 (last attempt), boot slot_a |
| 4 | 0 | flip active to slot_b, `bBootLunEn=2`, reset |
| 5 | slot_b | boot slot_b (successful: no decrement) |

At most three consecutive slot_a failures, then slot_b, **provided each failure ends in a
reset that re-enters BL1**. A frozen kernel does not do that by itself (the 12-17 freeze never
reset). The reset must come from the hardware watchdog; that is gate 2.

## 6. Limits of this analysis

- Static disassembly only; not exercised on the device (the retry==0 path has never
  been observed live). The `3 -> 2` decrement is the only live confirmation.
- The BL1 image was read from the running device; ABL was not traced beyond its identity to
  `abl_b`. A boot that never reaches BL1 again (stuck in ABL/fastboot, power loss) is not
  covered.
- The flip on retry==0 depends on slot_b keeping `successful=1`; do not clear it.
