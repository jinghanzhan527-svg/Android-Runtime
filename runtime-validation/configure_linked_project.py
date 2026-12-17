"""Modify only the disposable CI Xcode project Debug target, never Release."""
import argparse,json,pathlib

p=argparse.ArgumentParser()
p.add_argument("project",type=pathlib.Path)
p.add_argument("framework",type=pathlib.Path)
p.add_argument("adapter",type=pathlib.Path)
mode=p.add_mutually_exclusive_group()
mode.add_argument("--smoke",action="store_true")
mode.add_argument("--device",action="store_true")
a=p.parse_args()
fw=a.framework.resolve(); obj=a.adapter.resolve()
if not (fw/"RuntimeQEMU.framework/RuntimeQEMU").is_file() or not obj.is_file():
    raise SystemExit("Missing verified framework/adapter")
for path in (fw,obj):
    if any(c.isspace() for c in str(path)): raise SystemExit("Use CI paths without whitespace")
s=a.project.read_text()
needle='SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";'
macro='GCC_PREPROCESSOR_DEFINITIONS = ("$(inherited)");'
if s.count(needle)!=1 or s.count(macro)!=2:
    raise SystemExit("Unexpected project layout")
flags="DEBUG $(inherited)" + (" RUNTIME_VALIDATION_SMOKE" if a.smoke else "")
settings={
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS":flags,
    "FRAMEWORK_SEARCH_PATHS":"$(inherited) "+str(fw),
    "OTHER_LDFLAGS":"$(inherited) -framework RuntimeQEMU "+str(obj),
    "LD_RUNPATH_SEARCH_PATHS":"$(inherited) @executable_path/Frameworks",
}
s=s.replace(needle,"\n        ".join(f"{key} = {json.dumps(value)};" for key,value in settings.items()),1)
s=s.replace(macro,'GCC_PREPROCESSOR_DEFINITIONS = ("$(inherited)", "RUNTIME_QEMU_LINKED=1");',1)
a.project.write_text(s)
platform="physical device" if a.device else "pinned simulator"
print(f"PASS: temporary Debug target configured for {platform} framework; Release untouched")

