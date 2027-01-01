# SPDX-License-Identifier: GPL-2.0-only
#
# ZTE ZXHN F7610UV3 (China Unicom, HW V3.0, vid=16):
#  - ZX279133 (dual Cortex-A53), 512 MiB DDR, 256 MiB SPI-NAND.
#  - Stock flash layout matches ZXHN F7615UV3b: 23 MiB read-only factory
#    area (u-boot/others/parameter tags/wlan/usercfg/preplugin) + kernel
#    from 0x01700000. ZWRT uses a 16 MiB raw FIT kernel @0x01700000 +
#    216 MiB shared linux,ubi @0x02700000, keeping the tail 1 MiB bbt
#    reserved region untouched (same as the upstream zte_f7615uv3b profile).
#  - See device/zx279133-zte-f7610uv3.dts for verified vs inherited facts;
#    LED/button GPIO mapping is inherited from F7615UV3b and unverified.

define Device/zte_f7610uv3
  $(Device/zte-xgpon-onu-nand-ubi)
  DEVICE_VENDOR := ZTE
  DEVICE_MODEL := ZXHN F7610UV3
  DEVICE_DTS := zx279133-zte-f7610uv3
  KERNEL_SIZE := 16384k
  DEVICE_PACKAGES += \
	kmod-mt7915e \
	kmod-mt7916-firmware \
	kmod-zte-nnp-wed \
	zte-nnp-wed-diag \
	wpad-openssl \
	zte-wlan-caldata \
	$(ZTE_WIFI_MESH_PACKAGES)
  SUPPORTED_DEVICES := zte,f7610uv3 zte,zxhn-f7610uv3
endef
TARGET_DEVICES += zte_f7610uv3
