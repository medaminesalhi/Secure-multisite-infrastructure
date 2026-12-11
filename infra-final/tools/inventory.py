#!/usr/bin/env python3
import json, pathlib, subprocess, sys, shlex
site, root, state = sys.argv[1:]
root, state = pathlib.Path(root), pathlib.Path(state)
config = subprocess.check_output(['vagrant','ssh-config'],cwd=root,text=True)
# Only Vagrant hosts, preserve IdentityFile/Port and all settings verbatim.
hosts = {}
for line in config.splitlines():
    fields=shlex.split(line,comments=True)
    if fields and fields[0].lower()=='host' and len(fields)==2:
        hosts[fields[1]] = {}
if 'mysql-server' not in hosts: sys.exit('VM mysql-server absente du Vagrantfile / non démarrée')
path=state/'ssh-config'; path.write_text(config); path.chmod(0o600)
for h in hosts:
    hosts[h]={'ansible_host':h,'ansible_ssh_common_args':'-F '+shlex.quote(str(path))}
# Vagrant config explicitly controls the management SSH keys (not IPsec fencing SSH).
roles={'db':['mysql-server'],'k3s_control':['k3s-server'],'k3s_nodes':['k3s-server','k3s-agent'],'lb':['haproxy-master','haproxy-backup']}
out={'all':{'vars':{'site_id':site,'local_db_ip':'10.0.2.8' if site=='A' else '10.15.15.8','peer_db_ip':'10.15.15.8' if site=='A' else '10.0.2.8','expected_server_id':1 if site=='A' else 2,'db_name':'infrastructure_db','artifact_dir':str(root/'infra-final'/'artifacts' / site),'ansible_connection':'ssh'},'hosts':hosts,'children':{k:{'hosts':{h:{} for h in v if h in hosts}} for k,v in roles.items()}}}
(state/'inventory.json').write_text(json.dumps(out,indent=2))
