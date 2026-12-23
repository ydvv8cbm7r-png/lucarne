# Lucarne

Une petite app pour exploiter l'encoche du MacBook. Elle a sa place dans le Dock et dans la barre des menus.

**Passe la souris sur l'encoche**, elle s'ouvre :

- **Musique** : le morceau de Musique ou de Spotify, avec précédent, lecture ou pause, suivant ;
- **Fichiers** : glisse-les sur l'encoche pour les garder sous la main, ressors-les d'un glissement, ou envoie-les par **AirDrop** ;
- **Agenda** : ton prochain rendez-vous dans les 48 heures ;
- **Miroir** : la caméra, pour te voir avant une visio ;
- la date et la **batterie**, et la roue dentée pour les réglages.

**Fermée**, elle affiche de chaque côté, selon le moment : le **volume** quand tu le changes, le **chargeur** quand tu le branches ou le débranches, une petite animation quand la **musique** joue.

Chaque élément se coupe dans les réglages.

## Installer

Il faut macOS 14 ou plus récent et les outils Apple (`xcode-select --install`).

Sur la page GitHub du projet : **Code** > **Download ZIP**, puis dans le Terminal :

    bash ~/Downloads/lucarne-main/install.sh

Pour mettre à jour, retélécharge le ZIP (supprime d'abord l'ancien dossier `lucarne-main`) et relance la même commande.

## Autorisations

Lucarne ne demande rien au démarrage. Chaque accès est demandé quand tu cliques :

| Bouton | Autorisation | Pour quoi |
|---|---|---|
| Autoriser les boutons | Accessibilité | appuyer sur les touches lecture et piste |
| Mon agenda | Calendriers | lire le prochain rendez-vous |
| Miroir | Caméra | afficher l'image, seulement tant que l'encoche est ouverte |

Après une mise à jour, macOS les redemande : le script d'installation efface les anciennes, qui ne valent plus.

## Vie privée

Aucun appel réseau, aucune mesure d'audience. L'image de la caméra n'est ni enregistrée ni envoyée. Seuls les réglages et les emplacements des fichiers posés sont enregistrés sur le Mac.

## Limites de cette première version

- Le titre s'affiche pour Musique et Spotify, à partir du premier changement (lecture, pause, piste suivante). Il ne s'affiche pas pour une vidéo dans le navigateur.
- macOS continue d'afficher son propre indicateur de volume, en plus de celui de l'encoche.
- L'animation autour de l'encoche recouvre un peu la barre des menus pendant la musique ; elle se coupe dans les réglages.
- Sur un écran sans encoche, Lucarne en dessine une au centre de la barre des menus.

## Liaison avec Rebord

Lucarne écoute déjà les réglages envoyés par une autre app. Il suffira que Rebord publie cette annonce (et cache sa propre bulle) :

```swift
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("local.rebord.level"), object: nil,
    userInfo: ["kind": "brightness", "value": 0.6],   // volume, brightness ou keyboard ; de 0 à 1
    deliverImmediately: true)
```

## Désinstaller

Décoche « Ouvrir au démarrage », quitte Lucarne, puis mets `Lucarne.app` à la corbeille.
