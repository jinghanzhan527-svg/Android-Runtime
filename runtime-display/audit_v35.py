#!/usr/bin/env python3
"""Offline evidence audit; not a QEMU device realization/runtime test."""
import argparse,hashlib,pathlib,zipfile,json
p=argparse.ArgumentParser();p.add_argument("backup",type=pathlib.Path);a=p.parse_args()
expected="97b4affc463bde4f0b9907b518582f85597f430fcb590a260120990b2bd0159c"
if hashlib.sha256(a.backup.read_bytes()).hexdigest()!=expected:
    raise SystemExit("Not the exact v0.0.35 backup")
with zipfile.ZipFile(a.backup) as z:
    config=z.read("qemu-diagnostics/config-host.h").decode()
    symbols={line.split()[-1] for line in z.read("framework-exported-symbols.txt").decode().splitlines() if line.split()}
required=["virtio_gpu_device_realize","virtio_gpu_update_scanout","graphic_console_init",
          "qemu_console_lookup_by_index","qemu_console_surface","dpy_gfx_update",
          "register_displaychangelistener","unregister_displaychangelistener","pixman_image_get_data"]
result={"artifact":"v0.0.35 simulator only","symbols":{s:"_"+s in symbols for s in required},
        "pixman":"#define CONFIG_PIXMAN" in config,
        "tcg_interpreter":"#define CONFIG_TCG_INTERPRETER" in config,
        "sdl_disabled":"#undef CONFIG_SDL" in config,"gtk_disabled":"#undef CONFIG_GTK" in config,
        "vnc_disabled":"#undef CONFIG_VNC" in config,"device_realization_verified":False,
        "guest_output_verified":False}
print(json.dumps(result,indent=2))
if not all(result["symbols"].values()) or not result["pixman"]:
    raise SystemExit("Missing expected display symbols")
