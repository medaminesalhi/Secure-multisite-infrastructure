#!/usr/bin/env bash
# Run after OPNsense Unbound records and ACLs are configured.
set -euo pipefail
command -v dig >/dev/null || { echo 'Installer dnsutils : sudo apt install dnsutils'; exit 1; }
for item in 'student.lab.test 10.0.2.100' 'student-b.lab.test 10.15.15.100'; do
  read -r name expected <<< "$item"
  actual=$(dig @192.168.56.201 "$name" A +short +time=2 +tries=1)
  [[ "$actual" == "$expected" ]] || { echo "DNS OPNsense incorrect pour $name : $actual (attendu $expected)"; exit 1; }
done
# Remove only stale aliases, preserve other names and comments. Backup first.
sudo cp -a /etc/hosts "/etc/hosts.before-infra-dns.$(date +%Y%m%d%H%M%S)"
sudo python3 - <<'PY'
from pathlib import Path
p=Path('/etc/hosts'); names={'student.lab.test','student-b.lab.test'}; out=[]
for line in p.read_text().splitlines(keepends=True):
    head,sep,comment=line.partition('#'); fields=head.split()
    if len(fields)>1 and any(x.lower().rstrip('.') in names for x in fields[1:]):
        rest=[x for x in fields[1:] if x.lower().rstrip('.') not in names]
        if rest: out.append('\t'.join([fields[0]]+rest)+(' #'+comment if sep else '\n'))
        elif sep: out.append('#'+comment)
    else: out.append(line)
p.write_text(''.join(out))
PY
sudo tee /usr/local/sbin/infra-dns-client.sh >/dev/null <<'EOF'
#!/bin/bash
set -e
resolvectl dns vboxnet0 192.168.56.201
resolvectl domain vboxnet0 '~lab.test'
resolvectl default-route vboxnet0 no
EOF
sudo chmod 755 /usr/local/sbin/infra-dns-client.sh
# Independent timer: DNS failure cannot break route restoration.
sudo tee /etc/systemd/system/infra-final-dns.service >/dev/null <<'EOF'
[Unit]
Description=DNS split horizon lab.test
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/infra-dns-client.sh
EOF
sudo tee /etc/systemd/system/infra-final-dns.timer >/dev/null <<'EOF'
[Unit]
Description=Maintain lab.test DNS on vboxnet0
[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
[Install]
WantedBy=timers.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now infra-final-dns.timer
sudo systemctl start infra-final-dns.service
sudo resolvectl flush-caches
timeout 8 resolvectl query student.lab.test
timeout 8 resolvectl query student-b.lab.test
curl --noproxy '*' -fsS --max-time 10 https://student.lab.test/health/ready
