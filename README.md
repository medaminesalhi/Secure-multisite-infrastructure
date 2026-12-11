# Secure Multisite HA Infrastructure

**Infrastructure multisite sécurisée, haute disponibilité applicative et réplication de données.**

![OPNsense](https://img.shields.io/badge/OPNsense-Firewall-orange?style=flat-square)
![IPsec](https://img.shields.io/badge/IPsec-IKEv2-087F8C?style=flat-square)
![K3s](https://img.shields.io/badge/K3s-Kubernetes-326CE5?style=flat-square)
![MySQL](https://img.shields.io/badge/MySQL-8.0-4479A1?style=flat-square)
![Ansible](https://img.shields.io/badge/Ansible-IaC-EE0000?style=flat-square)

## Présentation

Ce projet conçoit et met en œuvre une infrastructure distribuée sur deux sites interconnectés par un VPN IPsec. Il combine sécurité réseau, haute disponibilité locale, orchestration de conteneurs et réplication de bases de données autour d'une application de gestion d'étudiants, **Student Manager**.

L'objectif est de réduire les interruptions de service, de protéger les échanges intersites et de rendre le déploiement et la maintenance reproductibles. L'architecture privilégie un seul serveur MySQL autorisé à écrire afin de limiter les risques de divergence.

## Architecture

```mermaid
flowchart TB
    U[Clients autorisés]
    subgraph A[Site A - Principal]
        FA[OPNsense A]
        VA[VIP 10.0.2.100]
        HA[HAProxy Master / Backup + Keepalived]
        TA[Traefik Ingress]
        PA[Student Manager - K3s / FastAPI]
        DA[(MySQL A - Primary)]
        FA --> VA --> HA --> TA --> PA --> DA
    end
    subgraph B[Site B - Secours]
        FB[OPNsense B]
        VB[VIP 10.15.15.100]
        PB[Student Manager - Site B]
        DB[(MySQL B - Replica)]
        FB --> VB --> PB --> DB
    end
    U --> FA
    U --> FB
    FA <-->|IPsec IKEv2| FB
    DA -.->|Transactions GTID via IPsec| DB
    DB -.->|Connexion TCP 3306| DA
```

Le site A héberge le Primary MySQL et un cluster K3s composé de deux nœuds. HAProxy répartit les requêtes HTTP entre les nœuds et Keepalived maintient une adresse IP virtuelle. Le site B fournit un accès à l'application et conserve une copie répliquée des données. Le schéma représente le fonctionnement nominal recherché ; il ne suppose pas une haute disponibilité intégrale des deux sites.

### Plan d'adressage

| Composant | Site A | Site B |
|---|---|---|
| Réseau LAN | `10.0.2.0/24` | `10.15.15.0/24` |
| Passerelle OPNsense | `10.0.2.1` | `10.15.15.1` |
| WAN (dernière configuration du lab) | `172.20.10.5` | `172.20.10.4` |
| VIP applicative | `10.0.2.100` | `10.15.15.100` |
| MySQL | `10.0.2.8` | `10.15.15.8` |
| Accès applicatif | HTTPS / 443 | HTTP / 80 |

Sur le site A, HAProxy Master et Backup utilisent respectivement `10.0.2.5` et `10.0.2.6`. Le serveur K3s utilise `10.0.2.9` et le worker `10.0.2.10`. L'interface d'administration OPT1 d'OPNsense est `192.168.56.201/24` ; le poste d'administration est `192.168.56.200`. Les adresses WAN peuvent varier selon le réseau DHCP utilisé.

## Stack technique

| Technologie | Responsabilité |
|---|---|
| OPNsense / PF | Filtrage, routage, NAT et segmentation |
| IPsec / IKEv2 | Tunnel VPN site-à-site |
| HAProxy | Reverse proxy, load balancing et health checks |
| Keepalived / VRRP | Basculement de l'adresse IP virtuelle |
| Docker / containerd | Construction et exécution des images |
| K3s / Traefik | Orchestration et routage des requêtes HTTP |
| FastAPI / Uvicorn / Jinja2 | Application web et interface utilisateur |
| MySQL 8.0 / GTID | Persistance et réplication asynchrone |
| Bash / SSH / systemd | Contrôle de basculement MySQL et fencing |
| Ansible / Ansible Vault | Configuration automatisée et gestion des secrets |
| Prometheus / Grafana | Supervision prévue via les playbooks et Helm |
| mysqldump | Sauvegardes logiques MySQL |

## Sécurité réseau

### VPN IPsec

Le tunnel utilise IKEv2, une authentification par clé prépartagée (PSK) et des politiques IPsec en mode tunnel. Les sélecteurs protègent les échanges entre `10.0.2.0/24` et `10.15.15.0/24`. Les associations de sécurité ESP observées utilisent AES-GCM-128. Les secrets et le matériel de clé ne sont pas publiés.

Les règles WAN permettent la négociation du VPN, tandis que les règles IPsec contrôlent les paquets internes après déchiffrement. Cette séparation permet d'autoriser uniquement les services nécessaires.

### Flux réseau autorisés ou requis

| Interface / sens | Source | Destination | Service | Utilité |
|---|---|---|---|---|
| WAN | Passerelle distante | Passerelle locale | UDP 500 | Négociation IKEv2 |
| WAN | Passerelle distante | Passerelle locale | UDP 4500 | NAT Traversal si utilisé |
| WAN | Passerelle distante | Passerelle locale | ESP (IP 50) | Trafic chiffré natif, si utilisé |
| OPT1 A | Poste admin | OPNsense A | TCP 80, ICMP | Administration du lab et diagnostic |
| OPT1 A | Poste admin | VIP A | TCP 443 | Accès HTTPS local |
| OPT1 A | Poste admin | VIP B | TCP 80 | Accès applicatif distant |
| IPsec A | MySQL B | MySQL A | TCP 3306 | Connexion de réplication |
| IPsec A | MySQL B | MySQL A | TCP 22 | Fencing distant, si activé |
| IPsec B | Sources A autorisées | VIP B | TCP 80 | Accès au site distant |

Cette matrice documente les flux utiles et les règles observées sur OPT1 ; elle ne constitue pas un export exhaustif des deux firewalls. Les ports MySQL et SSH ne doivent pas être publiés sur le WAN. Les règles doivent être restreintes aux hôtes et réseaux concernés. L'administration HTTP du lab doit être remplacée par HTTPS pour un environnement réel.

L'accès du poste d'administration au site B a nécessité un traitement spécifique : sa source `192.168.56.200` est hors des sélecteurs LAN du tunnel. La correction étudiée combine BINAT et une politique SPD manuelle liée au Child SA. L'accès HTTP a été rétabli pendant les tests ; la configuration NAT finale exacte reste à documenter.

## Haute disponibilité et déploiement applicatif

### Chemin d'une requête sur le site A

```text
Client HTTPS
    -> VIP Keepalived (10.0.2.100:443)
    -> HAProxy (terminaison TLS, répartition round-robin)
    -> Traefik sur les nœuds K3s (:80)
    -> Service Kubernetes (:80)
    -> Pod FastAPI / Uvicorn (:8000)
    -> MySQL (10.0.2.8:3306)
```

Keepalived gère la VIP avec VRRP. HAProxy utilise des contrôles de disponibilité HTTP sur `/health/ready` pour retirer les backends défaillants de la rotation. Le trafic interne entre HAProxy et Traefik utilise HTTP dans la configuration du laboratoire ; la terminaison TLS externe est assurée par HAProxy.

Le Deployment Kubernetes définit deux réplicas de Student Manager, avec une préférence de placement sur des nœuds distincts, des limites de ressources, des probes de disponibilité et d'activité, ainsi qu'une configuration injectée via ConfigMap et Secret. Les conteneurs fonctionnent sans privilèges root dans le manifeste Site A.

### Application Student Manager

| Méthode | Route | Description |
|---|---|---|
| GET | `/` | Consultation des étudiants |
| POST | `/students` | Ajout d'un étudiant |
| GET | `/health/live` | Vérification du processus applicatif |
| GET | `/health/ready` | Vérification de la connexion MySQL |

## Réplication et reprise après incident

| Paramètre | MySQL A | MySQL B |
|---|---|---|
| Rôle nominal | Primary | Replica |
| `server_id` | 1 | 2 |
| `gtid_mode` | ON | ON |
| `enforce_gtid_consistency` | ON | ON |
| Binary logs / format | ON / ROW | ON / ROW (cible) |
| `read_only` | OFF | ON |
| `super_read_only` | OFF | ON |

MySQL B initie la connexion au Primary A sur TCP 3306, reçoit les événements des binary logs et applique les transactions via ses relay logs. Le positionnement automatique GTID permet de récupérer les transactions manquantes encore disponibles après une interruption. La réplication est unidirectionnelle en fonctionnement nominal : A accepte les écritures et B reste en lecture seule.

Un mécanisme expérimental de failover a été mis en place sur B avec un timer systemd et un script de fencing distant. Le contrôleur doit confirmer l'arrêt et l'isolation de MySQL A avant de promouvoir B ; il vérifie également l'application des transactions reçues. Le verrouillage du service A (`masked`) a été observé lors d'un test.

**Limites :** une coupure IPsec ou une panne physique du site A ne suffit pas à déclencher une promotion sûre avec ce mécanisme. Un arbitrage indépendant est nécessaire pour couvrir ces scénarios sans risque de split-brain. Le retour de A doit être contrôlé : comparer les GTID, réconcilier les données, resynchroniser le Replica et confirmer un seul Primary. Une réplication asynchrone n'offre pas de garantie de perte de données nulle.

## Organisation du dépôt

```text
secure-multisite-ha-infrastructure/
├── ansible/
│   ├── inventories/lab/       # Inventaire et variables des hôtes
│   ├── playbooks/             # Déploiement et exploitation
│   ├── roles/                 # Rôles de configuration
│   └── requirements.yml
├── apps/student-manager/
│   ├── app/                   # FastAPI, accès MySQL et templates HTML
│   ├── sql/                   # Schéma initial
│   ├── requirements.txt
│   └── Dockerfile.site-a      # Image applicative Site A
├── kubernetes/site-a/         # Namespace, Deployment, Service, Ingress
├── helm/site-a/               # Configuration du monitoring
├── scripts/                   # Déploiement, TLS et contrôles Site A
├── packer/opnsense/           # Configuration de construction de l'image
├── network-routes.yml
└── README.md
```

Arborescence basée sur le dépôt partagé et le pack de compléments Site A. Les dossiers Kubernetes, Helm et scripts Site A sont disponibles dans ce pack et doivent être intégrés au dépôt s'ils ne le sont pas déjà. Le rôle web Nginx historique n'est pas le chemin applicatif principal de la version K3s.

## Déploiement

### Prérequis

- Serveurs du laboratoire provisionnés et accessibles par SSH ; inventaire Ansible adapté au réseau.
- OPNsense configuré sur chaque site, avec LAN distincts et VPN IPsec fonctionnel.
- K3s disponible sur les deux nœuds du site A.
- Ansible, Docker et outils de gestion du laboratoire installés sur le poste de déploiement.
- Variables d'environnement et secrets applicatifs configurés dans Ansible Vault. Ne pas placer de mots de passe en clair dans Git.

### Déploiement du site A

Les commandes suivantes s'appuient sur les scripts du pack Site A, lancés depuis la racine du dépôt. Le script utilise la configuration SSH du laboratoire ; adapter l'inventaire avant exécution.

```bash
bash scripts/site-a.sh preflight
bash scripts/site-a.sh database
bash scripts/site-a.sh image
bash scripts/site-a.sh app
bash scripts/site-a.sh ha
bash scripts/site-a-check.sh
```

Ou, après validation des prérequis, exécuter `bash scripts/site-a.sh deploy` pour enchaîner les phases database, image, app et ha.

Pour configurer HTTPS avec l'autorité de certification du laboratoire :

```bash
bash scripts/site-a-tls.sh
bash scripts/site-a.sh tls
```

Le certificat est prévu pour `student.lab.test`. Installer uniquement le certificat public de la CA sur les clients autorisés. Un redéploiement HA standard peut rétablir le frontend HTTP seul : réappliquer la configuration TLS ensuite si nécessaire.

### Accès aux applications

| Service | Adresse depuis un réseau autorisé |
|---|---|
| Student Manager A | `https://10.0.2.100` |
| Student Manager B | `http://10.15.15.100` |
| Administration OPNsense A | `http://192.168.56.201` |

L'accès dépend des routes du client et des règles firewall. Pour un client du réseau management A, les routes utilisées pendant le laboratoire sont :

```bash
sudo ip route replace 10.0.2.100/32 via 192.168.56.201 dev vboxnet0
sudo ip route replace 10.15.15.100/32 via 192.168.56.201 dev vboxnet0
```

Ces routes ne remplacent ni les règles de filtrage ni les politiques IPsec nécessaires. Adapter le nom de l'interface au poste utilisé.

## Tests et diagnostic

### Réseau et IPsec — sur OPNsense

```bash
ifconfig
netstat -rn -f inet
swanctl --list-sas
swanctl --list-conns
setkey -DP
pfctl -sr
pfctl -sn
```

Vérifier une IKE SA `ESTABLISHED`, une Child SA `INSTALLED`, les sélecteurs LAN attendus et les règles effectives. Les captures réseau sur `enc0` permettent d'observer le trafic interne IPsec ; une capture sur WAN permet d'observer l'enveloppe chiffrée.

### Application — sur le serveur K3s

```bash
sudo kubectl get nodes -o wide
sudo kubectl -n student-manager get deployment,pods,svc,ingress -o wide
sudo kubectl -n student-manager logs -l app=student-manager --tail=100
nc -vz -w 5 10.0.2.8 3306
```

Depuis le client, après installation de la CA du laboratoire (et en utilisant son chemin réel) :

```bash
curl --cacert "$HOME/.local/share/site-a-pki/ca.crt" \
  --resolve student.lab.test:443:10.0.2.100 \
  https://student.lab.test/health/ready
curl -fsS --max-time 10 http://10.15.15.100/
```

### Haute disponibilité — sur les serveurs HAProxy

```bash
systemctl is-active haproxy keepalived
ip -br -4 addr
sudo haproxy -c -f /etc/haproxy/haproxy.cfg
```

La VIP doit être présente sur un seul serveur. Lors d'une fenêtre de test contrôlée, vérifier son déplacement vers le Backup si le Master devient indisponible, puis restaurer le service et mesurer le temps de reprise.

### MySQL — sur les serveurs de données

Sur le Primary :

```sql
SELECT @@server_id, @@gtid_mode, @@read_only, @@super_read_only;
SHOW MASTER STATUS;
SHOW FULL PROCESSLIST;
```

Sur le Replica :

```sql
SHOW REPLICA STATUS\G
SELECT @@server_id, @@read_only, @@super_read_only;
```

Vérifier `Replica_IO_Running=Yes`, `Replica_SQL_Running=Yes`, `Auto_Position=1`, l'absence d'erreurs et le rattrapage des GTID. Ajouter un étudiant de test unique sur A et confirmer sa présence sur B. En l'absence d'écritures concurrentes, comparer également le contenu des tables sur les deux serveurs :

```bash
set -o pipefail
mysql -u root -p -N -B infrastructure_db -e \
  'SELECT id, full_name, created_at FROM students ORDER BY id' | sha256sum
```

Des empreintes identiques valident l'égalité du contenu au moment du contrôle. Ne pas supprimer les bases ni réinitialiser les GTID pour contourner une erreur de réplication.

## Sauvegarde et supervision

Les playbooks Site A prévoient des sauvegardes logiques MySQL, la collecte de dumps et une sauvegarde du datastore K3s pendant une fenêtre de maintenance. Les sauvegardes doivent être stockées sur un support indépendant, protégées et testées en restauration sur une instance isolée.

```bash
bash scripts/site-a.sh backup
bash scripts/site-a.sh collect
```

Le déploiement de la supervision via Helm est prévu par `bash scripts/site-a.sh monitoring`. Il nécessite Helm, un accès aux charts et des ressources suffisantes. La supervision complète des VM, de MySQL, d'OPNsense et des alertes reste à valider ; ne pas exposer Grafana publiquement sans contrôle d'accès.

## État du projet et perspectives

| Fonctionnalité | État constaté lors des tests |
|---|---|
| VPN IPsec entre les deux sites | Connexion et flux intersites observés |
| HAProxy et Keepalived | Services actifs, accès VIP validé ; délai de bascule à mesurer |
| K3s / Traefik / Student Manager | Deux Pods Ready observés sur les deux nœuds A |
| HTTPS sur A | Accès HTTPS validé en laboratoire |
| Réplication GTID A → B | Validée lors de tests initiaux ; resynchronisation à revalider après les essais de panne |
| Fencing MySQL automatique | Isolation du Primary A observée |
| Promotion de B et failback | Validation de bout en bout à compléter |
| Sauvegardes et restauration | Exports et scripts disponibles ; restauration à tester |
| Monitoring | Configuration disponible ; collecte et alertes à confirmer |
| Routage SQL dynamique / failover global | Évolutions envisagées |

Les prochaines améliorations concernent la resynchronisation après bascule, la séparation lecture/écriture avec routage vers le Primary actif, l'arbitrage indépendant, la supervision de la réplication et les tests de reprise avec mesure du RPO et du RTO. L'architecture actuelle comporte encore des points uniques de défaillance, notamment une seule passerelle et un seul Control Plane K3s par site lorsqu'il est configuré ainsi.

## Bonnes pratiques de publication

Ne jamais versionner de clés SSH privées, de certificats privés, de mots de passe, de fichiers d'état locaux, de dumps SQL contenant des données personnelles ou de sauvegardes OPNsense non expurgées. Vérifier les fichiers déjà suivis par Git : `.gitignore` n'efface pas les secrets déjà commités. Révoquer et remplacer toute clé ou tout secret publié accidentellement. Les identifiants faibles du laboratoire doivent être remplacés avant un déploiement réel.

## Documentation technique

- [OPNsense](https://docs.opnsense.org/)
- [OPNsense — NAT before IPsec](https://docs.opnsense.org/manual/how-tos/ipsec-s2s-conn-binat.html)
- [HAProxy](https://docs.haproxy.org/)
- [K3s](https://docs.k3s.io/)
- [MySQL 8.0 — réplication GTID](https://dev.mysql.com/doc/refman/8.0/en/replication-gtids.html)
- [Ansible](https://docs.ansible.com/)

---

Projet académique d'ingénierie des infrastructures, de sécurité réseau et de DevOps, réalisé en binôme.
