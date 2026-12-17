import json,re,sys
d=json.load(sys.stdin)
candidates=[]
for runtime, devices in d.get("devices",{}).items():
    if ".iOS-" not in runtime: continue
    ver=tuple(int(x) for x in re.findall(r"\d+",runtime.split(".iOS-")[-1]))
    for item in devices:
        if item.get("isAvailable") is True and item.get("name","").startswith("iPad"):
            candidates.append((item.get("state")=="Booted",ver,item["name"],item["udid"]))
if not candidates: raise SystemExit("No available iPad simulator")
print(max(candidates)[-1])
