# Site A — completion pack

Patch additive, à extraire à la racine de `~/Documents/projet_infra_opensense`.
Conserve le Vagrantfile, l'inventaire actuel (avec groupes k3s, k3s_servers, k3s_agents), les rôles existants, Vault, OPNsense et IPsec. Ne contient ni clés privées ni mots de passe. Ne lance pas les anciens playbooks de migration en parallèle. Le code FastAPI et le SQL d'origine restent nécessaires.

## 1. Lancer le diagnostic

```bash
cd ~/Documents/projet_infra_opensense
bash scripts/site-a.sh preflight
```

Le script régénère la configuration SSH des cinq VM utilisées. Saisir le mot de passe du Vault à chaque lancement. Vérifier les noms de groupes avec `cd ansible && ansible-inventory --graph --ask-vault-pass` si nécessaire. Vérifier aussi que le serveur MySQL est bien 10.0.2.8.

## 2. Corriger le blocage APT si nécessaire

Le nouveau rôle vérifie chaque paquet installé et n'actualise APT que si un paquet manque. Il ne désactive ni les signatures ni les contrôles APT. Si un paquet manque et que la mise à jour échoue, exécuter :

```bash
vagrant ssh mysql-server -c 'ip route; ip -br -4 addr; getent ahostsv4 archive.ubuntu.com; sudo apt-get -o APT::Update::Error-Mode=any update'
```

`Temporary failure resolving` : vérifier DNS de la VM et d'OPNsense. `Network is unreachable` / timeout : vérifier route par défaut, connectivité WAN, NAT sortant et règle LAN. `404`, signature ou certificat : examiner dépôt, date système et messages exacts. Un verrou APT : attendre le processus normal de mise à jour, ne pas supprimer les fichiers lock. Ne pas changer la route ni OPNsense à l'aveugle. Même diagnostic sur les HAProxy si nécessaire.

## 3. Déployer l'application puis la VIP

```bash
bash scripts/site-a.sh database
bash scripts/site-a.sh image
bash scripts/site-a.sh app
bash scripts/site-a.sh ha
bash scripts/site-a-check.sh
```

Ou, après diagnostic : `bash scripts/site-a.sh deploy` (les quatre phases). Le build Docker a lieu sur Ubuntu; l'image est transférée par SSH vers les deux VM sans dossier partagé. Le build requiert Docker accessible à l'utilisateur et Internet. Chaque nouvelle exécution redémarre volontairement les pods pour prendre la nouvelle image et les secrets. Le compte MySQL de l'ancien web-server reste présent; les comptes des nœuds sont synchronisés au Vault. Si MySQL voit une IP source différente, inspecter `kubectl logs` et les logs MySQL avant d'ajuster les grants. Pas de wildcard `%`.

En cas d'erreur :

```bash
vagrant ssh k3s-server -c 'sudo k3s kubectl -n student-manager describe pods; sudo k3s kubectl -n student-manager logs -l app=student-manager --tail=100'
```

Navigateur depuis Ubuntu, via tunnel de test :

```bash
vagrant ssh k3s-server -- -N -L 8080:10.0.2.100:80
```

Ouvrir http://localhost:8080 avant TLS. Ne pas supprimer le web-server avant validation. Le HAProxy est reconfiguré séquentiellement après contrôle des deux backends; le port de stats reste localhost. Keepalived réutilise les templates d'origine.

## 4. HTTPS + DNS

```bash
bash scripts/site-a-tls.sh
bash scripts/site-a.sh tls
```

Certificat de laboratoire `student.lab.test`, terminaison TLS sur HAProxy, backend HTTP interne. HTTP redirige sauf `/health/` pour les contrôles. Installer uniquement `~/.local/share/site-a-pki/ca.crt` comme CA approuvée sur les clients du lab (ne jamais distribuer ca.key). Pour tester depuis Ubuntu sans modifier le DNS :

```bash
vagrant ssh k3s-server -- -N -L 8443:10.0.2.100:443
# Dans un autre terminal :
curl --cacert "$HOME/.local/share/site-a-pki/ca.crt" --resolve student.lab.test:8443:127.0.0.1 https://student.lab.test:8443/health/ready
```

Dans OPNsense, créer un Host Override Unbound `student.lab.test` vers la VIP pour les clients LAN routés; pour les clients WAN, utiliser l'adresse WAN publiée et NAT 80/443 vers la VIP. Vérifier les règles de filtrage et DNS des clients; pas de modifications automatisées OPNsense dans ce patch. L'accès direct dépend du réseau client. Relancer `site-a.sh ha` ou `deploy` sans `-e site_a_tls=true -e site_a_tls_pem=...` rétablit HTTP uniquement; après TLS utiliser `site-a.sh tls` pour reconfigurer les LB.

## 5. Monitoring (option séparée, RAM nécessaire)

Installer Helm sur le k3s-server via les instructions officielles https://helm.sh/docs/intro/install/ (vérifier architecture et provenance), puis :

```bash
bash scripts/site-a.sh monitoring
vagrant ssh k3s-server -c 'sudo k3s kubectl -n monitoring get pods,pvc,svc'
```

Le chart non épinglé par défaut peut être fixé avec `-e site_a_monitoring_chart_version=VERSION` après vérification de compatibilité. Le monitoring couvre Kubernetes et ses nœuds; exporters des VM HAProxy/MySQL, métriques FastAPI, alertes externes et dashboards métier restent à intégrer. Grafana n'est pas exposé publiquement. Pour y accéder : sur le serveur, `sudo k3s kubectl -n monitoring port-forward --address 127.0.0.1 svc/monitoring-grafana 3000:80`, puis depuis Ubuntu `vagrant ssh k3s-server -- -N -L 3000:127.0.0.1:3000`. Ouvrir http://localhost:3000. L'utilisateur admin et le mot de passe sont dans le Secret Grafana (ne pas publier); changer le mot de passe initial. Stockage local-path non redondant. Vérifier RAM/disque avant installation.

## 6. Backup

```bash
bash scripts/site-a.sh backup
bash scripts/site-a.sh collect
# Seulement lors d'une fenêtre de maintenance explicitement approuvée :
bash scripts/site-a.sh k3s-backup -e site_a_allow_downtime=true
```

MySQL : dump quotidien root-only et conservation locale 7 jours. `collect` récupère un dump frais dans `~/.local/share/site-a-backups/` (à copier régulièrement sur un stockage distinct chiffré). K3s : archive cohérente SQLite + token + configuration, avec arrêt temporaire du Control Plane. Ne couvre pas les volumes applicatifs/monitoring ni les images conteneur. Backup OPNsense à exporter via l'interface. Tester les restaurations sur un environnement isolé, jamais sur la base active. Documentation K3s : https://docs.k3s.io/datastore/backup-restore.

## 7. Validation finale

1. Vérifier deux pods Ready, ajouter un étudiant, actualiser, vérifier la persistance après suppression d'un seul pod.
2. Pendant une fenêtre de test, arrêter le service HAProxy sur le Master, vérifier la VIP et HTTP(S), redémarrer le service immédiatement après. Vérifier ensuite l'unicité de la VIP.
3. Tester l'arrêt d'un Worker, puis son redémarrage. Un seul Control Plane n'est pas HA; un seul MySQL et un seul OPNsense restent des SPOF.
4. Tester restauration MySQL sur une instance isolée et restauration K3s sur un cluster isolé. Documenter RPO/RTO mesurés.
5. Vérifier les dashboards et alertes; documenter les réglages réseau et les versions. Le site B, la réplication GTID, le failover DNS intersite et le DR global ne sont pas déployés ici.

## Limites

Patch vérifié statiquement, non exécuté sur tes VM. Aucun écrasement volontaire des fichiers existants (noms site-a dédiés). Les configurations HAProxy/MySQL sur les VM sont modifiées par Ansible avec sauvegarde de la configuration existante. Les opérations de production nécessitent validation. Aucune correction automatique du réseau, aucun contournement des signatures APT, aucune suppression de données. Les choix de TLS local, image locale et monitoring léger sont adaptés au lab, non à une production complète.
