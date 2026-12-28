<div align="center">

<img src="docs/design/app-icon.png" width="160" alt="iNet icon" />

# iNet

### Proxy natif macOS de capture de paquets et de débogage réseau

**Développé nativement en SwiftUI, avec un serveur MCP intégré et un système de plugins**

**Gratuit & Open Source**

> Capture / déchiffrement HTTPS / Mock / points d'arrêt / limitation de bande passante dans une seule app. Le MCP intégré permet aux agents comme Claude Code et Codex de lire et écrire les captures et d'orchestrer commutateurs de paramètres, rotations de cas et scénarios combinés. Le système de plugins prend en charge les plugins Swift intégrés et les plugins en processus externe.

[![Platform](https://img.shields.io/badge/Platform-macOS%2014%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%205.10-F05138?logo=swift&logoColor=white)](https://swift.org)
[![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-2F73BD)](https://developer.apple.com/swiftui/)
[![Version](https://img.shields.io/badge/Version-0.3.53-blue)](https://github.com/android0414/iNet)
[![Free & Open Source](https://img.shields.io/badge/Free%20%26%20Open%20Source-2EA44F?logo=opensourceinitiative&logoColor=white)](./LICENSE)
[![Tests](https://img.shields.io/badge/Tests-125%20passing-brightgreen)](https://github.com/android0414/iNet)

[中文](./README.md) · [English](./README.en.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Deutsch](./README.de.md) · **Français**

[Manuel d'utilisation](docs/使用说明.md) · [Spécification](docs/说明文档.md) · [Architecture](docs/架构文档.md) · [Guide MCP](docs/mcp-mock.md) · [SDK de plugins](docs/plugin-sdk.md)

</div>

---

## Qu'est-ce qu'iNet

iNet est un **proxy local de débogage réseau pour développeurs macOS**. Dans une seule fenêtre native, vous pouvez capturer le trafic, déchiffrer HTTPS par homme du milieu, analyser requêtes et réponses, mapper localement ou à distance, servir des mocks, déboguer avec des points d'arrêt, rejouer des requêtes et tout étendre avec des plugins. Il embarque aussi un **serveur MCP intégré** permettant aux agents comme Claude Code ou Codex de lire les captures et de configurer ou basculer les données mock.

- 🖥 **Vraiment natif**：SwiftUI + AppKit, pas d'Electron, aucune dépendance d'exécution tierce
- 🆓 **Gratuit & Open Source**：licence MIT — entièrement gratuit, sans achat intégré, abonnement ni compte ; code source et installateurs publics
- 🧭 **Espace de travail à panneaux déplaçables**：trois panneaux plus inspecteurs redimensionnables, proportions par défaut 21,6 % / 25,7 % / 52,7 %
- 🔒 **Déchiffrement HTTPS MITM**：Root CA générée automatiquement, certificats dynamiques par hôte, QR code dans l'app pour installer le certificat sur le téléphone
- 📱 **Capture mobile immédiate**：écoute par défaut `0.0.0.0:9090`, il suffit de saisir l'IP et le port ; HTTP ne nécessite aucun certificat
- 🧪 **Chaîne de débogage complète**：Map Local / Map Remote / conditions réseau / points d'arrêt / Compose & Replay / import-export HAR
- 🤖 **MCP × Mock**：serveur MCP Streamable HTTP intégré ; l'agent recherche les captures, exporte deux fichiers et pilote commutateurs de paramètres, rotations de cas et scénarios
- 🔌 **Système de plugins à deux voies**：plugins Swift intégrés + plugins en processus externe (`plugin.json` + stdin/stdout JSON), installation en un clic des exemples et modèles
- 🎨 **Sombre / suivre le système**：sombre par défaut ; vue JSON avec numéros de ligne, pliage, recherche et JSONPath

---

## Aperçu

| Espace de travail (sombre) | Espace de travail (clair) |
| --- | --- |
| ![Dark](docs/design/ui-mockup.png) | ![Light](docs/design/ui-mockup-light.png) |

| Inspecteur requête / réponse | Vue JSON |
| --- | --- |
| ![Detail](docs/design/detail-summary.png) | ![JSON](docs/design/json-body-editor.png) |

| Centre de plugins et MCP | Guide MCP | Guide d'extension des plugins |
| --- | --- | --- |
| ![Plugins](docs/design/mcp-plugin.png) | ![MCP Guide](docs/design/mcp-guide.png) | ![Plugin Guide](docs/design/plugin-extension-guide.png) |

Les 36 captures d'écran se trouvent dans [`docs/design/`](docs/design/).

---

## Fonctionnalités

### Proxy et capture

- Proxy HTTP/HTTPS local ; écoute LAN `0.0.0.0:9090` par défaut, bascule sur `127.0.0.1` ou port personnalisé (Outils → Changer le port du proxy…, changement à chaud)
- HTTPS MITM：génère la PacketLens Root CA au premier lancement, émet des certificats dynamiques par hôte CONNECT
- TLS amont vérifié via la chaîne de confiance du système (**la vérification des certificats serveur n'est jamais désactivée**)
- Connexions persistantes HTTP/1.1 avec réutilisation de la connexion amont
- Transfert en flux avec `Content-Length` / `Chunked` / `Connection-Close` et aperçu borné (512 Ko par défaut)
- Décompression gzip / deflate pour l'affichage et l'entrée des plugins
- Pass-through des tunnels CONNECT et liste d'exclusion SSL (jokers comme `*.example.com`)
- Capture du handshake WebSocket et relais bidirectionnel des octets après 101
- Identification de l'application cliente via `lsof`, enregistrement de l'adresse client et de l'IP amont
- Filtres multidimensionnels：application, domaine/IP, chemin, type de contenu, code de statut

### Espace de travail et inspecteur

- Trois panneaux déplaçables：barre latérale / liste de flux + résumé de sélection / inspecteur de détail
- Flux regroupés par hôte, colonnes：point d'état · ID · chemin · client · méthode · état · statut · heure · durée · Request · Response
- Un clic sur un en-tête de colonne trie (plus récent d'abord par défaut) ; la colonne chemin n'affiche que le chemin et s'adapte, avec défilement horizontal si étroit
- **Sélection automatique du flux le plus récent**：suit le plus récent jusqu'à un choix manuel, se verrouille à la sélection, reprend après effacement, filtrage ou suppression
- **Sélection multiple et actions groupées**：`⌘` clic, `Shift` plage, `⌘A` tout, `⌘⌫` supprimer, `Esc` quitter ; clic droit pour exporter ou supprimer
- Résumé de sélection：badges méthode/statut/schéma, hôte:port, URL, actions rapides, puces durée/taille/client/IP et grille de champs
- Inspecteur Request：`Header` / `Query` / `Body` / `Form` / `Raw` / `TreeView` / `Summary` / `Comment`
- Inspecteur Response affiche **Body** par défaut, bascule `Header` / `Raw` / `TreeView` / `Summary`
- Corps de formulaires et multipart affichés au format boundary standard ; TreeView passe en table clé-valeur pour les formulaires
- **Vue JSON**：numéros de ligne, coloration syntaxique, tout déplié par défaut, pliage, rendu incrémental, sélection libre multi-lignes avec `⌘C`, recherche champ/valeur avec saut et barre JSONPath en direct
- Tables clé-valeur et TreeView：clic droit pour copier clé ou valeur ; objets/tableaux copient le JSON du sous-arbre
- Barre latérale **Épinglé** pour hôtes/IP et URL épinglés ; les URL épinglées sont des entrées autonomes avec sous-chemins repliés par défaut
- Champ de filtre domaine/IP en bas de barre latérale : domaines, IPv4/IPv6, ports et URL complètes
- Compose & Replay：méthode et URL, Header/Query/Body/Form/Raw synchronisés dans les deux sens, menu de modèles, `⌘↩` pour envoyer

### Mapping, Mock et points d'arrêt

- **Map Local**：fichier / message HTTP / répertoire / corps inline ; le mapping de répertoire bloque `..`, les traversées encodées URL et les évasions par lien symbolique
- **Map Remote**：réécrit schéma, hôte, port, chemin et requête ; réécrit Host par défaut, option pour conserver l'en-tête Host d'origine
- **Conditions réseau**：perte de 100 %, réseaux mauvais/lent/moyen, préréglages 2G/3G/4G/Wi-Fi et bande passante, latence, perte personnalisées
- **Points d'arrêt**：phases Request / Response, correspondance par jokers, requête ou réponse modifiable, `Continue ⌘.` / `Abort ⌘\` / `Execute ⌘↩`
- **Import-export HAR**：export de tous, de la sélection ou d'une plage de chemins ; parseur HAR 1.2 intégré compatible iNet et formats courants Chrome / Safari / Charles ; type de document `.har` enregistré pour ouvrir directement dans Finder avec iNet

### MCP (Model Context Protocol)

Le plugin intégré `MCP Server` expose Streamable HTTP MCP sur `http://127.0.0.1:9100/mcp` :

| Catégorie | Outils |
| --- | --- |
| Données de capture (4) | `capture_search`, `capture_stats`, `capture_get`, `capture_export` |
| Configuration Mock (17) | `mock_status`, `mock_get_config`, `mock_set_enabled`, `mock_import_config`, `mock_upsert_endpoint`, `mock_delete_endpoint`, `mock_set_endpoint_enabled`, `mock_set_selection`, `mock_upsert_case`, `mock_delete_case`, `mock_upsert_parameter_route`, `mock_delete_parameter_route`, `mock_upsert_scenario`, `mock_activate_scenario`, `mock_delete_scenario`, `mock_reset_cycle`, `mock_preview_match` |

- Les agents peuvent rechercher par règles, lire les détails complets requête/réponse, exporter `request.txt` + `response.txt` en `<séquence>_<date>/<chemin-endpoint>` et les relire comme ressources MCP
- Trois usages mock typiques：**commutateur de paramètre entre anciennes et nouvelles données**, **choix multi-cas fixe / cycle / aléatoire / conditionnel**, **scénarios combinés** (plusieurs endpoints mockés ensemble)
- Écoute uniquement `127.0.0.1`, lié au cycle de vie du plugin ; port remplaçable via `PACKETLENS_MCP_PORT`

Connecter un agent :

```bash
# Claude Code
claude mcp add --transport http inet http://127.0.0.1:9100/mcp
```

```json
{
  "mcpServers": {
    "inet": { "type": "http", "url": "http://127.0.0.1:9100/mcp" }
  }
}
```

### Système de plugins

| Type | Intégration | Idéal pour |
| --- | --- | --- |
| Plugin Swift intégré | Implémenter `PacketLensPlugin`, enregistrer dans `BuiltinPluginCatalog` | Haute performance, accès aux capacités du cœur |
| Plugin en processus externe | `Plugins/<name>/plugin.json` + point d'entrée exécutable, stdin/stdout JSON | Itération rapide sans recompilation |

- Plugins intégrés：MCP Server, Audit performances et état, Détection de données sensibles, Audit d'en-têtes de sécurité
- Protocole externe：événement `flow.completed` → JSON `annotations` sur stdout ; délai 5 s, sortie max 1 Mo
- « Ajouter un plugin » dans le centre de plugins : installer depuis un dossier, installer l'exemple `json-audit`, créer le modèle `my-plugin`, ouvrir le dossier des plugins
- Deux fenêtres de guide dédiées dans le centre de plugins — « Utilisation et exemples MCP » et « Étendre les plugins : intégrés et externes » — avec copie en un clic

---

## Installation

### Télécharger le DMG (recommandé)

1. Téléchargez `iNet-0.3.53.dmg` depuis [`releases/0.3.53/`](releases/0.3.53/) (ou utilisez le même installateur à la racine du dépôt)
2. Ouvrez-le et glissez **iNet.app** dans **Applications**
3. Si Gatekeeper bloque le premier lancement : **Réglages Système → Confidentialité et sécurité → Ouvrir quand même**

### Compiler depuis les sources

Nécessite macOS 14+ et Xcode Command Line Tools (Swift 5.10+).

```bash
git clone https://github.com/android0414/iNet.git
cd iNet

make build          # build debug
make test           # exécute tous les tests (125)
make app            # génère dist/iNet.app
make dmg            # génère dist/iNet-<version>.dmg
```

---

## Démarrage rapide

1. **Lancement**：iNet démarre en thème sombre, écoute sur `0.0.0.0:9090` et commence la capture automatiquement
2. **Capturer le Mac**：icône réseau dans la barre d'outils pour activer le proxy système (ou pointer le client vers `127.0.0.1:9090`)
3. **Capturer HTTPS**：icône bouclier → « Installer et faire confiance au certificat racine »
4. **Capturer un téléphone**：même Wi-Fi, proxy Wi-Fi sur l'`IP:9090` affichée dans la pastille d'état ; pour HTTPS ouvrir `http://<IP>:9090/ssl` sur le téléphone et télécharger le certificat
5. **Configurer les mocks**：Outils → Centre de plugins → activer les réponses Mock, ou laisser un agent le faire via MCP
6. **Étendre avec des plugins**：Centre de plugins → Ajouter un plugin → installer depuis un dossier / créer un modèle / installer l'exemple

---

## Documentation

| Document | Contenu |
| --- | --- |
| [Manuel d'utilisation](docs/使用说明.md) | Manuel : installation, capture, sélection multiple, HAR, mapping, points d'arrêt, téléphone, MCP, plugins |
| [Spécification](docs/说明文档.md) | Positionnement, spécifications, limites de sécurité, limitations connues |
| [Architecture](docs/架构文档.md) | Couches, responsabilités des modules, concurrence, flux de données, extension, build et publication |
| [Notes de conception](docs/design.md) | Périmètre par version et historique des changements |
| [Guide MCP](docs/mcp-mock.md) | Liste des outils, règles de filtre et exemples Mock complets |
| [SDK de plugins](docs/plugin-sdk.md) | Protocole de plugin externe API v1, développement et exemples de plugins intégrés |
| [Capture mobile](docs/mobile-capture.md) | Capture LAN, installation des certificats iOS/Android et dépannage |
| [Conditions réseau](docs/network-conditions.md) | Préréglages de limitation et paramètres personnalisés |
| [Points d'arrêt](docs/breakpoints.md) | Règles, fenêtre et actions |
| [Captures d'écran](docs/design/) | 36 captures rendues hors écran |

> La documentation détaillée est principalement en chinois ; cette page et les métadonnées du dépôt sont multilingues.

---

## Technologies

| Domaine | Technologie |
| --- | --- |
| Langage | Swift 5.10 (Swift Package Manager) |
| UI | SwiftUI + AppKit (`NSTextView`, `NSSplitView`, `NSWindow`) |
| Réseau | Sockets POSIX, SecureTransport, parseur HTTP/1.1 maison |
| Concurrence | GCD, Swift Concurrency, Combine, Actors |
| MCP | Serveur Streamable HTTP + JSON-RPC 2.0 maison (sans dépendance tierce) |
| Tests | Swift Testing (125 tests / 20 suites) |

Structure du dépôt :

```text
Sources/
├── PacketLensCore/              # Bibliothèque cœur (proxy, TLS, mapping, Mock, MCP, export, modèles)
├── PacketLensBuiltinPlugins/    # Plugins intégrés
└── PacketLensApp/               # UI SwiftUI / AppKit et AppModel
Tests/PacketLensCoreTests/       # Tests unitaires et d'intégration
plugin-examples/json-audit/      # Exemple de plugin externe
scripts/                         # Packaging, tests, génération des captures
docs/                            # Documentation et captures
```

---

## Limites actuelles

- macOS 14+ uniquement (arm64)
- Capture mobile LAN en IPv4 seulement ; certaines apps Android 7+ ne font pas confiance aux CA utilisateur
- Les tunnels CONNECT non déchiffrés n'enregistrent que la cible et le nombre d'octets
- WebSocket ne capture que le handshake ; l'analyse structurelle des trames n'est pas encore implémentée
- L'analyse des trames HTTP/2 et la réécriture scriptée des réponses ne sont pas implémentées
- Les plugins externes s'exécutent avec vos privilèges utilisateur sans bac à sable — n'installez que des plugins de confiance

---

## Contribuer

Les Issues et PR sont les bienvenues !

1. Forkez le dépôt et créez une branche de fonctionnalité
2. Lancez `make test` avant de soumettre (les 125 tests doivent passer)
3. En cas de modification d'interface, lancez `./scripts/generate-design-shots.sh`
4. Ouvrez une PR en décrivant la motivation et la vérification

---

## Auteur

| Champ | Info |
| --- | --- |
| Nom | 王文旭 (Wang Wenxu) |
| Nationalité | Chine |
| E-mail | [wwx2mail@163.com](mailto:wwx2mail@163.com) |
| Dépôt | [android0414/iNet](https://github.com/android0414/iNet) |

---

## Licence

Ce projet est **gratuit et open source** sous la [MIT License](./LICENSE) :

- Copyright (c) 2026 王文旭 (Wang Wenxu)
- L'utilisation, la modification, la distribution et l'usage commercial sont autorisés sous réserve de conserver l'attribution et cette mention

---

## Remerciements

- Icône et marque：iNet
- Merci à toutes les personnes qui contribuent et utilisent le projet
