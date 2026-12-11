# INFRA FINAL — Site A / Site B

Pack complémentaire Ansible pour `projet_infra_opensense`. Il ne remplace ni le Vagrantfile, ni les playbooks existants, ni les VM, ni OPNsense. Les actions sensibles sont séparées et ne sont jamais exécutées par le playbook général.

## 0. Installation sur CHAQUE ordinateur

```bash
cd ~/Documents/projet_infra_opensense
unzip ~/Téléchargements/infra-final-ansible.zip
cd infra-final
sudo apt install ansible python3-yaml
chmod +x run.sh tools/*.sh
cp vault.example.yml vault.yml
chmod 600 vault.yml
nano vault.yml
ansible-vault encrypt vault.yml
```

Renseigner le mot de passe root MySQL LOCAL (chaîne entre guillemets), et le mot de passe du compte `replicator` de la SOURCE. Ils peuvent être différents d'un PC à l'autre. Si root utilise auth_socket et aucun mot de passe, renseigner une chaîne non vide : les commandes s'exécutent en root système, et le plugin socket reste utilisable. Ne pas mettre les secrets dans Git. Le pack n'inclut aucun mot de passe réel. Utiliser `ansible-vault edit vault.yml` pour modifier. `exporter_password` est facultatif (12 caractères minimum, lettres/chiffres et `_.!@%+=:-`). Changer les mots de passe faibles une fois le projet stabilisé, en coordination avec les comptes existants.

Le script construit automatiquement l'inventaire SSH depuis `vagrant ssh-config` du dépôt parent. Les noms de VM sont `mysql-server`, `k3s-server`, `k3s-agent`, `haproxy-master`, `haproxy-backup`. Si le binôme utilise d'autres noms, adapter `tools/inventory.py` avant exécution. Il faut que les VM soient déjà démarrées. `INFRA_PROJECT_ROOT` peut indiquer un autre dossier Vagrant (le pack doit être dans `infra-final` à cet emplacement pour les chemins d'artefacts). Ne pas exécuter les actions des deux sites simultanément sur le même PC : l'inventaire local est régénéré à chaque commande. Les paramètres SSH Vagrant existants sont conservés. Pour B, exécuter les commandes sur le PC du binôme, pas sur A.

Topologie attendue : A 10.0.2.8 (ID 1), B 10.15.15.8 (ID 2), MySQL 8.0.46, GTID ON, binlog ON, `log_replica_updates=ON` sur les futurs réplicas, base `infrastructure_db`, table `students(id,full_name,created_at)`. VIP A HTTPS 10.0.2.100, VIP B HTTP 10.15.15.100. Aucune modification IPsec ni règle NAT automatique.

## 1. Diagnostic et sauvegardes avant modification

Sur A :
```bash
./run.sh A check
./run.sh A state
./run.sh A backup
```
Sur B :
```bash
./run.sh B protect
./run.sh B state
./run.sh B backup
```
`protect` désactive les deux timers de failover connus puis persiste le mode lecture seule. Si le service est masqué, voir `rejoin`. Les JSON sont dans `artifacts/A/mysql-state.json` et `artifacts/B/mysql-state.json`. Transférer celui de B à A de manière sûre (les JSON ne contiennent pas de mot de passe). Ne pas transférer vault.yml ni les clés privées. Pour comparer, arrêter temporairement les écritures applicatives sur A et reprendre les deux états après stabilisation, puis :
```bash
python3 tools/compare-state.py artifacts/A/mysql-state.json /chemin/mysql-state-B.json
```
Les GTID seuls ne prouvent pas l'identité des données. La somme SHA256 couvre précisément la table students. Des GTID différents peuvent être légitimes (opérations d'administration) mais le pack refuse de les ignorer automatiquement.

## 2. Réparer la réplication actuelle A -> B (priorité)

A doit être la source autoritaire, en lecture/écriture, B protégé et timer désactivé. Si A contient des écritures qui n'existent pas sur B ET B contient des écritures propres, ARRÊT : exporter les deux bases et réconcilier les données avant toute action. Ne jamais RESET MASTER / RESET REPLICA ALL / injecter des GTID vides / ignorer les erreurs.

Sur B :
```bash
./run.sh B replica -e confirm_replica=B
./run.sh B state
```
Le playbook prend une sauvegarde, vérifie la source via IPsec avec TLS, refuse un ID incorrect, des GTID divergents ou purgés et des canaux nommés, configure le canal GTID et vérifie les deux threads. TLS `SOURCE_SSL=1` assure le chiffrement mais ne vérifie pas l'identité du certificat : pour un réseau non maîtrisé configurer la CA source et `SOURCE_SSL_VERIFY_SERVER_CERT=1` avec un nom DNS correspondant. L'IPsec reste nécessaire.

Si le compte replicator a été supprimé ou le mot de passe est erroné, et seulement après confirmation du rôle A :
```bash
# A : les changements de compte restent locaux (sql_log_bin=0)
./run.sh A grant -e confirm_authority=A
# B : reprendre ensuite
./run.sh B replica -e confirm_replica=B
```
Ne pas relancer `grant` si la connexion fonctionne. `grant` n'enlève pas d'éventuels droits préexistants ; vérifier SHOW GRANTS. Si `skip_networking=1`, supprimer uniquement le fichier de récupération temporaire responsable après sauvegarde et protection, puis redémarrer MySQL. Si `log_replica_updates=OFF`, corriger la configuration MySQL existante et redémarrer pendant une maintenance, avant `replica`. Ne pas activer d'autres filtres de réplication ; `replica` configure `REPLICATE_DO_DB=(infrastructure_db)`, adapté au binlog ROW existant, et conserve les autres filtres existants : vérifier `SHOW REPLICA STATUS\G` (aucun autre filtre conflictuel).

Si `replica` indique des transactions purgées, des erreurs 1062/1032, ou des GTID divergents, le pack s'arrête volontairement : backup A et B, examiner les lignes divergentes et les éventuelles écritures B. Une nouvelle initialisation de B depuis une sauvegarde cohérente de A ou une reconstruction sur nouvelle instance est nécessaire dans certains cas. Ne pas écraser B sans sauvegarde et validation. Si les threads sont OK mais les empreintes restent différentes, même procédure de réconciliation (un redémarrage de la réplication ne répare pas une divergence historique).

Validation : sur les deux PC `./run.sh A state` / `./run.sh B state`, compare-state ci-dessus sans écritures concurrentes. Puis ajouter un étudiant depuis le site A, vérifier sa présence sur B, tester l'écriture refusée sur B. L'application B actuelle peut répondre HTTP 500 lors d'une insertion : c'est une limitation d'interface, pas une preuve de panne MySQL. Désactiver le formulaire côté B si souhaité, après inspection du code actuel ; aucun remplacement de FastAPI dans ce pack.

## 3. Sauvegardes et test de restauration

```bash
./run.sh A backup
./run.sh A restore-test -e confirm_restore_test=true
./run.sh A k3s-backup
```
Sur B : `./run.sh B backup` et `./run.sh B k3s-backup` si le binôme utilise le même cluster. Les backups quotidiens sont dans `/var/backups/infra-final/mysql`, rétention 14 jours, checksum SHA256. Chaque invocation manuelle collecte aussi un dump hors VM sous `artifacts/<site>`. Le timer ne copie pas automatiquement hors VM ; relancer la collecte régulièrement ou créer une sauvegarde hors site. Les anciens timers sont listés, jamais supprimés : désactiver l'ancien timer de sauvegarde socket s'il échoue ou duplique le nouveau, après identification exacte. Le dump métier ne sauvegarde pas comptes MySQL, procédures/événements ni GTID. Le test restaure dans un schéma temporaire sur A, sans binlog, et le supprime ; ne jamais exécuter sur un Replica. Le backup K3s inclut SQLite ou snapshot etcd intégré, token et configuration. Il contient des secrets, à conserver chiffré et hors Git ; le backup ne couvre pas les volumes persistants externes ni un datastore externe. Pour une restauration K3s, suivre le guide correspondant au datastore et à la version, sur une VM de test isolée, jamais sur le cluster actif à l'aveugle. Voir https://docs.k3s.io/datastore/backup-restore.

OPNsense : sur chaque GUI, System > Configuration > Backups, exporter le fichier XML, le garder chiffré hors VM. Capturer les règles WAN/LAN/OPT1/IPsec, NAT et les sélecteurs Phase 2. Pas d'API configurée ni de clé fournie : aucune modification automatique OPNsense. Contrôler la restauration sur VM de test ; ne pas restaurer aveuglément une configuration avec des interfaces différentes.

## 4. Monitoring (A, puis B si nécessaire)

L'ancien échec était un problème DNS vers GitHub sur K3s. On télécharge le chart sur le PC Ubuntu. Installer Helm 3 sur ce PC depuis la procédure officielle https://helm.sh/docs/intro/install/ ; Helm doit aussi exister sur k3s-server. Pour conserver la version vue dans le dernier log, essayer :
```bash
tools/prepare-monitoring.sh 94.5.0
./run.sh A monitoring -e "chart_file=$PWD/artifacts/monitoring/kube-prometheus-stack-94.5.0.tgz"
```
La version est explicitement sélectionnée : si indisponible, choisir une version publiée compatible avec le K3s en place, en vérifiant `helm search repo prometheus-community/kube-prometheus-stack --versions`. Le checksum local détecte une corruption de transfert, ne remplace pas la vérification de provenance du chart.

Si les VM ne peuvent pas télécharger les images, préparer sur Ubuntu (Docker actif, suffisamment de disque, architecture amd64 comme le labo) :
```bash
tools/prepare-monitoring.sh 94.5.0 --images
./run.sh A monitoring -e "chart_file=$PWD/artifacts/monitoring/kube-prometheus-stack-94.5.0.tgz" -e "image_archive=$PWD/artifacts/monitoring/monitoring-images.tar"
```
Les images extraites des manifests sont importées dans containerd via `k3s ctr images import`. Certains opérateurs/chart peuvent générer des images supplémentaires : vérifier les événements `ImagePullBackOff`, importer les images manquantes sur les deux nœuds ; ne pas désactiver globalement les contrôles TLS ou DNS. Si le chart modifie ses valeurs ou si Helm échoue, inspecter avant un nouvel upgrade. Ce profil réduit la consommation de RAM mais n'active pas de stockage persistant Prometheus/Grafana ; métriques et dashboards personnalisés peuvent être perdus après recréation des Pods. Les alertes par défaut sont présentes, pas de destinataire email/Slack configuré.

Accès local à Grafana (sur A, depuis le dépôt parent ou avec `cd ..`) :
```bash
vagrant ssh k3s-server -c 'sudo k3s kubectl -n monitoring get pods,svc'
vagrant ssh k3s-server -c 'sudo k3s kubectl -n monitoring get secret monitoring-grafana -o jsonpath="{.data.admin-password}" | base64 -d; echo'
vagrant ssh k3s-server -- -L 3000:127.0.0.1:3000 'sudo k3s kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80 --address 127.0.0.1'
```
Ouvrir http://127.0.0.1:3000 (admin + mot de passe). Vérifier le nom exact du service/secret si différent. Pas de port Grafana publié sur le WAN.

### Exporter MySQL
Télécharger le binaire Linux amd64 `mysqld_exporter` officiel (https://github.com/prometheus/mysqld_exporter/releases), vérifier l'archive avec son checksum officiel puis extraire le binaire ; calculer `sha256sum` du binaire vérifié. Ajouter `exporter_password` au Vault. Exemple :
```bash
./run.sh A mysql-exporter -e exporter_binary=/chemin/mysqld_exporter -e exporter_sha256=SHA256_DU_BINAIRE
```
Sur B, le compte exporter est local. La création de compte nécessite une exception administrative temporaire : `read_only` reste ON, seul `super_read_only` est brièvement OFF et réactivé dans `always`. Ne faire cela qu'avec des comptes applicatifs sans privilège SUPER/CONNECTION_ADMIN et aucun admin concurrent ; après interruption, remettre immédiatement `SET PERSIST super_read_only=ON`. Commande B : `./run.sh B mysql-exporter -e allow_replica_exporter_setup=true -e exporter_binary=/chemin/mysqld_exporter -e exporter_sha256=SHA256_DU_BINAIRE`.
```bash
./run.sh A scrape-config -e '{"mysql_scrape_targets":["10.0.2.8:9104","10.15.15.8:9104"]}'
```
N'ajouter B qu'une fois sa métrique accessible depuis K3s A. Le port 9104 est privé ; autoriser uniquement le réseau/nœuds de monitoring via les règles appropriées (pour B à travers IPsec), jamais WAN. Le compte exporter a des privilèges de lecture étendus nécessaires à la collecte ; ne pas partager. Vérifier les cibles `UP` dans Prometheus et `mysql_up`, `mysql_slave_status_slave_io_running`, `mysql_slave_status_slave_sql_running`, `mysql_slave_status_seconds_behind_master` (noms à confirmer selon version exporter). Les métriques système/Kubernetes sont fournies par la stack. HAProxy (stats actuellement localhost 8404) et IPsec ne sont pas exposés automatiquement : vérifier les services et VIP avec `verify`, l'état SA dans OPNsense (`swanctl --list-sas`). Leur collecte Prometheus continue nécessite un exporter/configuration spécifique et une règle réseau, non fournis sans vérification de la configuration réelle.

## 5. Failover automatique expérimental — uniquement après étape 2 validée

Si A doit rester toujours Primary, SAUTER cette étape et garder les timers désactivés. Ce contrôleur ne remplace pas un quorum : il couvre uniquement la panne du service MySQL A alors que SSH A est joignable. Pas de promotion en cas de panne de PC, d'IPsec ou de réseau. Réplication asynchrone : RPO potentiellement non nul. Le test fait tomber A volontairement. Ne jamais redémarrer/unmask A après promotion B tant que B n'a pas été gelé/resynchronisé ou que A n'est pas protégé en Replica. Pas de failback automatique aveugle. Le script utilise un nouveau compte et une nouvelle clé, sans supprimer les anciens fichiers.

1. B : `./run.sh B failover-key`. Transférer uniquement `artifacts/B/fence_key.pub` vers A.
2. A : `./run.sh A fence -e fence_pub_file=/chemin/fence_key.pub`. Transférer `artifacts/A/fence_known_hosts` à B de façon sûre ; vérifier qu'il correspond bien à la clé hôte SSH de A.
3. B : `./run.sh B failover -e fence_known_hosts_file=/chemin/fence_known_hosts` (installation, timer désarmé).
4. A actif et B synchronisé, autoriser TCP22 B->A dans IPsec, vérifier que les deux anciens timers restent désactivés. B : `./run.sh B failover -e fence_known_hosts_file=/chemin/fence_known_hosts -e arm_failover=true`. Le playbook exige les deux threads Yes et le refus du fencing sur A actif. Ne jamais armer pendant une maintenance de A.
5. Test planifié : A `vagrant ssh mysql-server -c 'sudo systemctl stop mysql'` depuis le dépôt parent. Sur B : `sudo journalctl -u infra-final-failover.service --no-pager -n 60` dans la VM, puis état MySQL. Le script exige une confirmation SSH, masque le service A, attend toutes les transactions reçues et ne promeut B qu'en l'absence d'erreurs SQL. Il ne garantit pas les transactions non reçues. En cas d'échec, pas de deuxième tentative automatique : le marqueur `attempted` impose une intervention.
6. Après test, ne pas réarmer automatiquement ; B : `./run.sh B protect` seulement si tu décides de bloquer les écritures, ou `sudo systemctl disable --now infra-final-failover.timer` dans sa VM pour conserver B autoritaire. La procédure de failback ci-dessous conserve les données B. Pour réarmer plus tard, après failback et preuve de A Primary/B Replica synchronisé, archiver les marqueurs `attempted` et `promoted` dans `/var/lib/infra-final-failover` manuellement, puis répéter étape 4. Ne pas effacer les marqueurs pour contourner un échec.

## 6. Failback contrôlé B -> A -> B

Si A a été masqué et B est devenu Primary, **B est l'autorité**, même si A est ton PC. Arrêter les tests applicatifs et garder tous les timers désactivés. Si les historiques divergent dans les deux sens, ne pas promouvoir automatiquement.

```bash
# B, alors encore en lecture/écriture : créer le compte inverse local
./run.sh B grant -e confirm_authority=B
./run.sh B backup
# A, après confirmation que B est l'autorité : rejoin si A est masqué
./run.sh A rejoin -e confirm_rejoin=A
# A : déjà protégé en lecture seule; sinon ./run.sh A protect
./run.sh A replica -e confirm_replica=A
```
La réplication inverse doit être autorisée TCP3306 A->B via IPsec, et le Vault A doit contenir le mot de passe de replicator B. `rejoin` n'est prévu que pour une VM masquée/arrêtée ; en cas d'erreur il la remasque. Si A contient des GTID non présents sur B, le playbook refuse de joindre : sauvegarder et réconcilier (RPO non nul possible). Vérifier A reçoit B et données identiques. **Maintenir B en lecture seule après le gel, sans modification concurrente ni redémarrage non contrôlé.**
```bash
# B : geler et exporter l'état final
./run.sh B freeze
# transférer artifacts/B/mysql-state.json vers A
# A : vérifie pair gelé en direct, GTID et checksum puis promeut A
./run.sh A promote -e confirm_promote=A -e peer_state_file=/chemin/mysql-state-B.json
# B : reprendre A comme source, remettre le secret de réplication A dans le Vault B
./run.sh B replica -e confirm_replica=B
```
Si A est désormais autoritaire mais le compte replicator A manque, `./run.sh A grant -e confirm_authority=A` avant de reconfigurer B. Après failback, effectuer les tests de l'étape 2. Aucun script ne redirige automatiquement les applications vers le serveur distant : dans l'état demandé, A écrit localement et B lit localement. Une panne totale de site et une redirection transparente exigent une architecture supplémentaire (arbitrage indépendant, routage applicatif ou SQL, VIP/DNS global), non installée. Ne pas activer ProxySQL ou Global LB par défaut car B doit rester en lecture seule.

## 7. Routes, validation, documentation
```bash
# A, depuis le pack (demande sudo sur Ubuntu)
./run.sh A routes -e confirm_routes=true --ask-become-pass
./run.sh A verify
# Tests volontairement perturbateurs, seulement après réplication validée
./run.sh A test-ha -e confirm_ha_test=true
./run.sh A test-pod -e confirm_pod_test=true
```
Routes restaurées périodiquement si vboxnet0 a bien 192.168.56.200/24. Pour retirer le timer : `sudo systemctl disable --now infra-final-routes.timer`; supprimer les unités et routes uniquement si elles ne sont plus nécessaires. Vérifier les deux sites et les SA IPsec après reboot, ainsi que la VIP sur un seul HAProxy. `test-ha` arrête temporairement Keepalived Master et le relance dans `always`; en cas de coupure SSH ou Ctrl+C, relancer manuellement Keepalived. `test-pod` supprime un seul Pod si deux prêts ; Kubernetes le remplace. Une requête HTTP 200 après transfert ne démontre pas zéro interruption, mesurer le temps de coupure séparément. Pour tester la perte IPsec, laisser les timers de failover désarmés lors de la première coupure ; vérifier B reste read_only, puis reprise du tunnel et des deux threads.

Exécution groupée NON destructive (diagnostic, backup MySQL + K3s, vérification), après stabilisation :
```bash
./run.sh A site-a
```
Le script ne lance ni failover, ni promotion, ni monitoring, ni modifications OPNsense automatiquement. Les commandes sont séparées pour contrôler les effets. Garder `artifacts/` en dehors de Git, car backups et token K3s sont sensibles.

## 8. Contrôles avant usage
Le pack est construit à partir des journaux de déploiement et de l'archive antérieure du projet, pas d'une copie actuelle de toutes les configurations A/B. Il a été vérifié statiquement (YAML, Bash, Python, inventaire simulé) ; il n'a pas été exécuté contre vos machines. Avant les actions qui écrivent, lancer `./run.sh A replica --syntax-check -e confirm_replica=A` (ne fait aucun changement), puis la même commande pour les playbooks utiles et le site concerné. Ne pas utiliser `--check` comme preuve d'absence d'effet pour un playbook utilisant des commandes shell : privilégier les actions de diagnostic et la syntaxe. Les dépendances sont Ansible Core, SSH/Vagrant, MySQL 8.0 et systemd existants, K3s/Helm pour le monitoring. Pas de reconstruction complète ni de garantie d'idempotence absolue (backups horodatés et redémarrages de canal intentionnels).

Références :
- https://dev.mysql.com/doc/refman/8.0/en/change-replication-source-to.html
- https://dev.mysql.com/doc/refman/8.0/en/replication-gtids-auto-positioning.html
- https://docs.k3s.io/add-ons/import-images
- https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack
