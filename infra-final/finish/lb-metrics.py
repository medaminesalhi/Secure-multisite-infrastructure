#!/usr/bin/env python3
"""Read-only local lab exporter. LAN only; no credentials or configuration returned."""
import csv, io, json, os, socket, ssl, subprocess, sys, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
IP=sys.argv[1]
TLS=ssl._create_unverified_context()  # health probe, not TLS validation
OPENER=urllib.request.build_opener(urllib.request.ProxyHandler({}),urllib.request.HTTPSHandler(context=TLS))
def command(*args):
    return subprocess.run(args,capture_output=True,text=True,timeout=2,check=False)
def probe(url):
    try:
        with OPENER.open(url,timeout=2) as r: return int(r.status==200)
    except Exception: return 0
def active(unit):
    try: return int(command('systemctl','is-active','--quiet',unit).returncode==0)
    except Exception: return 0
def tcp(host,port):
    try:
        with socket.create_connection((host,port),timeout=1): return 1
    except OSError: return 0
def metric(name,labels,value):
    encoded=','.join(k+'='+json.dumps(str(v)) for k,v in labels.items())
    return f'{name}'+('{'+encoded+'}' if encoded else '')+f' {value}'
def collect():
    m=[]
    for unit in ('haproxy','keepalived'):
        m.append(metric('infra_service_active',{'service':unit},active(unit)))
    try:
        addrs=json.loads(command('ip','-j','-4','addr','show').stdout)
        vip=int(any(a.get('local')=='10.0.2.100' for i in addrs for a in i.get('addr_info',[])))
        m.append(metric('infra_vip_owned',{},vip))
    except Exception: pass
    m.append(metric('infra_http_ready',{'target':'site-a'},probe('https://10.0.2.100/health/ready')))
    for ip in ('10.0.2.9','10.0.2.10'):
        m.append(metric('infra_http_ready',{'target':ip},probe('http://'+ip+'/health/ready')))
    m.append(metric('infra_tcp_reachable',{'target':'opnsense-dns'},tcp('10.0.2.1',53)))
    m.append(metric('infra_tcp_reachable',{'target':'mysql-a'},tcp('10.0.2.8',3306)))
    try:
        with OPENER.open('http://127.0.0.1:8404/stats;csv',timeout=2) as r: raw=r.read(1000000).decode('utf-8')
        rows=list(csv.DictReader(io.StringIO(raw.removeprefix('# '))))
        if not rows or 'pxname' not in rows[0] or 'status' not in rows[0]: raise ValueError('CSV unavailable')
        m.append(metric('infra_haproxy_stats_available',{},1))
        for row in rows:
            if row.get('svname') not in ('FRONTEND','BACKEND') and row.get('svname'):
                status=row.get('status','')
                m.append(metric('infra_haproxy_backend_up',{'backend':row['pxname'],'server':row['svname']},int(status.startswith('UP'))))
    except Exception:
        m.append(metric('infra_haproxy_stats_available',{},0))
    return ('\n'.join(m)+'\n').encode()
class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path!='/metrics': self.send_error(404); return
        body=collect(); self.send_response(200); self.send_header('Content-Type','text/plain; version=0.0.4'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self,*args): pass
ThreadingHTTPServer((IP, 9815),Handler).serve_forever()
