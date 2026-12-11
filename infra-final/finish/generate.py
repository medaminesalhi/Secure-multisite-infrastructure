from pathlib import Path
import json, yaml
out=[]
for name,ips,port in [('infra-lb',['10.0.2.5','10.0.2.6'],9815),('infra-mysql',['10.0.2.8'],9104)]:
    def meta(n=name): return {'name':n,'namespace':'monitoring','labels':{'infra-final':'site-a','release':'monitoring','infra-job':name}}
    out.append({'apiVersion':'v1','kind':'Service','metadata':meta(),'spec':{'ports':[{'name':'metrics','port':port,'targetPort':port}]}})
    # Legacy Endpoints and explicit EndpointSlice support either discovery mode.
    out.append({'apiVersion':'v1','kind':'Endpoints','metadata':meta(),'subsets':[{'addresses':[{'ip':ip} for ip in ips],'ports':[{'name':'metrics','port':port,'protocol':'TCP'}]}]})
    # K8s mirrors manually managed Endpoints to EndpointSlices by default; do not duplicate them.
    out.append({'apiVersion':'monitoring.coreos.com/v1','kind':'ServiceMonitor','metadata':meta(),'spec':{'selector':{'matchLabels':{'infra-job':name}},'jobLabel':'infra-job','endpoints':[{'port':'metrics','interval':'30s','scrapeTimeout':'25s'}]}})
rules=[('InfraExporterDown','up{job=~"infra-lb|infra-mysql"} == 0','2m','Exporter inaccessible'),('InfraServiceStopped','infra_service_active == 0','1m','HAProxy ou Keepalived arrêté'),('InfraVipMissing','sum(infra_vip_owned) != 1','1m','VIP absente ou dupliquée parmi les hôtes observés'),('InfraMySQLDown','mysql_up{job="infra-mysql"} == 0','1m','MySQL A indisponible'),('InfraAppDown','infra_http_ready{target="site-a"} == 0','2m','Application A indisponible depuis un répartiteur'),('InfraDNSPortDown','infra_tcp_reachable{target="opnsense-dns"} == 0','2m','Port TCP DNS OPNsense non joignable')]
out.append({'apiVersion':'monitoring.coreos.com/v1','kind':'PrometheusRule','metadata':{'name':'infra-site-a','namespace':'monitoring','labels':{'infra-final':'site-a','release':'monitoring'}},'spec':{'groups':[{'name':'infra-site-a','rules':[{'alert':a,'expr':e,'for':f,'labels':{'severity':'warning'},'annotations':{'summary':s}} for a,e,f,s in rules]}]}})
queries=[('MySQL A','mysql_up{job="infra-mysql"}','stat'),('VIP : nombre de propriétaires visibles','sum(infra_vip_owned)','stat'),('HAProxy / Keepalived','infra_service_active','timeseries'),('Disponibilité HTTP','infra_http_ready','timeseries'),('OPNsense DNS TCP / MySQL TCP','infra_tcp_reachable','timeseries'),('État des backends HAProxy (si CSV accessible)','infra_haproxy_backend_up','timeseries'),('CPU K3s (%)','100 * (1 - avg by(instance)(rate(node_cpu_seconds_total{mode="idle"}[5m])))','timeseries'),('RAM K3s (%)','100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)','timeseries'),('Pods étudiants Ready','sum(kube_pod_status_ready{namespace="student-manager",condition="true"})','stat'),('Connexions MySQL','mysql_global_status_threads_connected','timeseries'),('Disponibilité des exporteurs','up{job=~"infra-lb|infra-mysql"}','timeseries'),('CSV HAProxy disponible','infra_haproxy_stats_available','stat')]
panels=[]
for i,(title,expr,kind) in enumerate(queries):
    panels.append({'id':i+1,'title':title,'type':kind,'datasource':{'type':'prometheus','uid':'prometheus'},'targets':[{'expr':expr,'refId':'A','instant':kind=='stat'}],'gridPos':{'x':(i%2)*12,'y':(i//2)*8,'w':12,'h':8}})
dash={'uid':'infra-site-a','title':'Infrastructure multisite - Site A','schemaVersion':39,'version':1,'refresh':'30s','time':{'from':'now-1h','to':'now'},'panels':panels,'tags':['infra-final']}
out.append({'apiVersion':'v1','kind':'ConfigMap','metadata':{'name':'infra-site-a-dashboard','namespace':'monitoring','labels':{'grafana_dashboard':'1','infra-final':'site-a'}},'data':{'infra-site-a.json':json.dumps(dash,ensure_ascii=False)}})
Path(__file__).with_name('monitoring-resources.yml').write_text(yaml.safe_dump_all(out,sort_keys=False,allow_unicode=True))
