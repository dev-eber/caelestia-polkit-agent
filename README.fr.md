# caelestia-polkit-agent

[English](README.md) · [Русский](README.ru.md) · [中文](README.zh.md) · **Français**

Boîte de dialogue d'authentification **polkit** pour [Całestia](https://github.com/caelestia-dots) / [Quickshell](https://quickshell.org) —
empreinte digitale et mot de passe dans une carte compacte, entièrement stylée avec les jetons Material You,
la typographie et les animations du shell.

Remplace l'agent standard `polkit-kde-authentication-agent-1`.

<p align="center">
  <img src="docs/screenshots/fr/fingerprint.png" width="440" alt="Attente de l'empreinte">
  <img src="docs/screenshots/fr/password.png" width="440" alt="Saisie du mot de passe">
</p>

## Fonctionnalités

- **Empreinte.** Icône du capteur pulsante, titre « Placez le doigt sur le capteur » et texte de la requête —
  on voit ce que l'on autorise avant même de toucher.
- **Mot de passe.** Un bouton pleine largeur « Utiliser le mot de passe » se transforme en champ de saisie ;
  le focus est immédiat, Entrée valide, et une flèche dans le champ fait de même.
- **Erreurs.** Un mot de passe incorrect fait trembler le champ, le vide et l'entoure de rouge. Les messages
  PAM sont également traduits.
- **Compte verrouillé.** Si `pam_faillock` a verrouillé le compte, la boîte affiche
  « Compte verrouillé jusqu'à HH:MM — utilisez votre empreinte » et masque la saisie du mot de passe tant
  qu'une empreinte est possible : celui-ci serait de toute façon refusé, tandis que l'empreinte est
  vérifiée avant faillock et fonctionne toujours. Sans empreinte possible (pas de capteur, pas
  d'empreintes enregistrées, ou pas de `pam_fprintd` dans `/etc/pam.d/polkit-1`), le champ reste
  disponible, car c'est la seule façon d'entrer.
- **Pas de capteur / pas d'empreintes.** Le plugin interroge `fprintd-list` et affiche directement le champ
  de mot de passe lorsque l'empreinte est indisponible. **fprintd est facultatif :** sans lui, la boîte ne
  demande que le mot de passe.
- **Sudo.** La même carte répond aux demandes `sudo -A` via `askpass.py` (voir ci-dessous).
- **Localisation.** 52 langues, choisies selon la locale du système ; l'anglais sert de repli.
- **Compact.** Carte de 340 px, centrée sur l'écran actif (KWin).

## Captures d'écran

| État | Contenu |
|---|---|
| <img src="docs/screenshots/fr/fingerprint.png" width="360"> | Attente de l'empreinte : titre, texte de la requête, « Utiliser le mot de passe », « Annuler » |
| <img src="docs/screenshots/fr/password.png" width="360"> | Saisie du mot de passe : champ focalisé avec un texte indicatif |
| <img src="docs/screenshots/fr/error.png" width="360"> | Mot de passe incorrect : contour rouge et secousse |
| <img src="docs/screenshots/fr/locked.png" width="360"> | Compte verrouillé : avertissement ; la saisie n'est masquée que si une empreinte est possible |

## Prérequis

| Composant | Version |
|---|---|
| Quickshell | ≥ 0.3 (module `Quickshell.Services.Polkit`) |
| Całestia shell | actuelle |
| polkit | — |
| fprintd | facultatif — empreinte uniquement |
| glib2 (`gdbus`) | facultatif — carte d'empreinte pour sudo |

## Installation

```bash
git clone https://github.com/dev-eber/caelestia-polkit-agent.git \
  ~/.config/caelestia/plugins/polkit-agent
```

Le plugin prend lui-même le sujet polkit : au démarrage il arrête l'agent Plasma standard et masque
`plasma-polkit-agent.service` pour qu'une reconnexion ne le relance pas. Si vous retirez le plugin
plus tard, restaurez l'agent standard :

```bash
systemctl --user unmask plasma-polkit-agent.service
systemctl --user start plasma-polkit-agent.service
```

Si un autre agent possède encore le sujet polkit, le plugin ne peut pas s'enregistrer : il affiche
une notification expliquant la situation au lieu d'échouer silencieusement.

Redémarrez le shell :

```bash
systemctl --user restart caelestia-shell.service
```

Le plugin est chargé automatiquement par le `PluginLoader` de Całestia ; il peut être désactivé dans les
réglages (`Plugins` → `disabledPlugins`).

## PAM

Pour l'empreinte dans les requêtes polkit, `/etc/pam.d/polkit-1` :

```
#%PAM-1.0
auth        sufficient  pam_fprintd.so max-tries=2 timeout=30
auth        include     system-auth
account     include     system-auth
password    include     system-auth
session     include     system-auth
```

> Si fprintd n'est pas installé, supprimez la ligne `pam_fprintd` — la boîte n'utilisera que le mot de passe.

`timeout` correspond au temps d'attente d'un doigt avant que PAM ne passe au mot de passe.

## Sudo (askpass)

Les demandes de `sudo -A` s'affichent dans la même carte. Pointez `SUDO_ASKPASS` vers `askpass.py` :

```bash
SUDO_ASKPASS=~/.config/caelestia/plugins/polkit-agent/askpass.py sudo -A apt upgrade
```

L'assistant interroge le shell en cours via une socket privée dans `XDG_RUNTIME_DIR` et renvoie le mot de
passe à sudo. Si le shell ou le plugin ne tourne pas, kdialog ou zenity prend le relais : sudo reste
utilisable pendant un redémarrage du shell ou avant la connexion. Une seule demande est affichée à la
fois ; Échap ou Annuler la rejette (sudo échoue comme après un mauvais mot de passe).

L'empreinte pour `sudo` est vérifiée par PAM : si `/etc/pam.d/sudo` utilise `pam_fprintd` (la configuration
habituelle d'un système avec capteur), sudo attend un doigt avant de demander le mot de passe. Le plugin
observe la vérification fprintd sur le bus système et affiche la même carte que polkit : l'empreinte
pulsante, le bouton « Utiliser le mot de passe » qui se transforme en champ, et Annuler au même endroit.
La carte affiche la commande sudo en attente, prend le même focus clavier, et un mot de passe incorrect
re-demande dans la même carte : le champ tremble et se vide comme pour un mot de passe polkit refusé.
Annuler (ou Échap) interrompt la demande sudo avant le lancement de la commande. L'état d'empreinte se
ferme sur une correspondance ou après 30 s ; la saisie du mot de passe prend le relais quand l'étape PAM
abandonne.
La carte est masquée pendant le verrouillage de la session : elle ne reste pas à l'écran après le
déverrouillage.

## Localisation

La langue suit la locale du système : `LC_ALL` → `LC_MESSAGES` → `LANG` → `Qt.locale()`, région comprise
(`pt_BR`, `zh_CN`, `zh_TW`). Les langues inconnues retombent sur l'anglais.

Prises en charge : `en` `ru` `uk` `be` `de` `fr` `es` `it` `pt` `pt_BR` `nl` `pl` `cs` `sk` `hu` `ro` `bg`
`el` `tr` `sv` `da` `nb` `fi` `et` `lv` `lt` `is` `he` `ar` `fa` `hi` `th` `vi` `id` `ms` `zh_CN` `zh_TW`
`ja` `ko` `ca` `gl` `eu` `sr` `hr` `sl` `mk` `sq` `ka` `hy` `az` `kk` `uz`.

Ajouter une langue se fait en une entrée dans `i18n.js` (clés : `fpPrompt`, `enterPassword`, `authRequired`,
`usePassword`, `cancel`, `password`, `locked`, `fpTimeout`, `wrongPassword`).

## Limites

PAM est séquentiel : `pam_fprintd` garde la conversation, donc un mot de passe saisi avant que PAM ne le
demande reste dans le champ et est transmis au moment voulu (après la fenêtre d'empreinte). Interrompre l'attente
de l'empreinte depuis le bouton est impossible : l'assistant polkit s'exécute en root dans un bac à sable
(`ProtectHome`, `PrivateTmp`, `/var` en lecture seule), ni fichier d'état ni signal ne l'atteignent.

## Structure

```
caelestia-polkit-agent/
├── main.qml                 # la boîte de dialogue (Scope + StyledWindow)
├── askpass.py               # assistant qui route les demandes `sudo -A` vers la boîte de dialogue
├── FingerprintPulse.qml     # empreinte pulsante partagée par les deux cartes
├── i18n.js                  # 52 langues, choisies selon la locale système
├── metadata.json            # manifeste du plugin Całestia
├── docs/screenshots/<lang>/*.png  # captures d'écran
├── README.md                # anglais (par défaut)
├── README.ru.md             # russe
├── README.zh.md             # chinois
├── README.fr.md             # français
└── LICENSE                  # MIT
```

## Licence

MIT
