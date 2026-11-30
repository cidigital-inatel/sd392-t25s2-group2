import csv
from pathlib import Path

def load(name):
    with open(name, newline="") as f:
        rows=list(csv.DictReader(f))
    data={r["flow_key_hex"].lower(): (int(r["packet_count"]),int(r["byte_count"]),int(r["duration_hex"],16)) for r in rows}
    if len(data)!=len(rows): raise ValueError("Chaves duplicadas: "+name)
    return data
a=load("features_esperadas.csv")
b=load("features_pcap_grande_completo_gap40.csv")
missing=a.keys()-b.keys(); extra=b.keys()-a.keys(); different=[k for k in a.keys()&b.keys() if a[k]!=b[k]]
print(f"Esperadas={len(a)} RTL={len(b)} faltantes={len(missing)} extras={len(extra)} divergentes={len(different)}")
for k in sorted(missing|extra|set(different)): print(k,a.get(k),b.get(k))
raise SystemExit(int(bool(missing or extra or different)))
