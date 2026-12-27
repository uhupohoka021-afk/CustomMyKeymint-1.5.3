# RKP vb_state kernel patch (from RKP-Mfr-Auto-Match)

`template/rkpvb/` carries the RKP `map[8]` boot-state spoof from
[Najip/RKP-Mfr-Auto-Match](https://github.com/Najip/RKP-Mfr-Auto-Match)
(release `v0.4.8`), adapted to CustomMyKeymint:

- `rkpvb_lkm.sh` is a trimmed integration of the upstream loader. It keeps the
  boot-state path (`bp_addr`, `duck_uid`, `apps`) and drops the manufacturer
  spoof, Zygisk companion, maker and keeper paths.
- `ko/*.ko`, `lkmloader` and `helper/arm64-v8a/rkpvb_va` are the upstream
  prebuilt artifacts from release `v0.4.8`. They are arm64 only.
- State is kept under `/data/misc/keystore/omk/data/rkp_vb/`; the WebUI app
  management page reads and writes the `apps` list and the `auto` switch.

The kernel side does not alter any signed certificate bytes. It sets a CPU
hardware breakpoint on `i2d_ASN1_OCTET_STRING` for the threads of Duck Detector
and the selected apps only, so those processes read `green` for the RKP
ProvisioningInfo `vb_state`.

Upstream sources are kept here for reference and rebuilds:

- `rkpvb.c`, `rkpvb_cbor.h`, `rkpvb_apps.h`, `rkpvb_mfr.h`, `Kbuild`,
  `Makefile`, `DESIGN.md`, `rkpvb_va.c`, `rkpvb_jstr.c`, `rkpvb_kimg.c`,
  `Android.mk`, `Application.mk`.
- License: GPL-3.0 (see `LICENSE`).

The upstream module also supports non-GKI/custom kernels with an object built
for that kernel. This integration ships the upstream built-in GKI objects
(`android12-5.10` ... `android17-6.18`) and uses `lkmloader` to fit vermagic.
