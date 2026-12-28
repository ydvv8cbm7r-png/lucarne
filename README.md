# Lucarne

Une petite app pour exploiter l'encoche du MacBook. Elle a sa place dans le Dock et dans la barre des menus.

**Passe la souris sur l'encoche**, elle s'ouvre :

- **Musique** : la pochette de l'album **sur une platine** (le disque tourne, le bras se pose et se relève), en **vinyle** ou carrée ; des couleurs qui s'accordent avec elle ; le spectre du son en **barres, pulsation, onde ou points** ; l'**avancement** du morceau, où cliquer (ou glisser) pour sauter ; et précédent, lecture ou pause, suivant (Musique ou Spotify). Un clic sur la pochette ou sur le spectre change de style, ou passe par les réglages ;
- **Fichiers** : glisse-les sur l'encoche pour les garder sous la main, ressors-les d'un glissement, ou envoie-les par **AirDrop** ;
- **Agenda** : ton prochain rendez-vous dans les 48 heures (les suivants aussi quand il a de la place), et un bouton **Rejoindre** quand il contient une réunion en ligne (Zoom, Meet, Teams, Webex, Whereby, FaceTime, Jitsi) ;
- **Miroir** : la caméra, pour te voir avant une visio ;
- **Minuteur** : l'icône à côté de la batterie ouvre quatre durées (5, 15, 25 ou 50 minutes), avec pause et « + 1 min » ;
- la date et la **batterie**, et la roue dentée pour les réglages.

**Fermée**, elle affiche de chaque côté, selon le moment : le **volume** quand tu le changes, le **chargeur** quand tu le branches ou le débranches (et une alerte à 20 % puis 10 % de batterie), avec un fin contour de la couleur de l'alerte, qui fait le tour de l'encoche puis redescend au niveau de la batterie, la **pochette** (ou son disque qui tourne) à gauche et le **spectre** à droite quand la musique joue. Quand le morceau change, son **titre** descend un instant sous l'encoche. Le **minuteur** y fait défiler le temps qui reste, puis l'encoche s'allume et le Mac sonne. **Cinq minutes avant un rendez-vous**, elle te prévient. Pendant la musique, un **halo** aux couleurs de la pochette bat autour d'elle avec les graves.

**Balaye l'encoche à deux doigts** : à gauche ou à droite pour changer de morceau, vers le bas pour l'ouvrir, vers le haut pour la fermer.

**Animations** : elles suivent chaque image de l'écran, soit 60 par seconde sur un MacBook Air et 120 sur un écran ProMotion (hors mode économie d'énergie, que macOS limite à 60). Un réglage permet de rester à 60 pour ménager la batterie.

Avec **Rebord** ouvert, la **luminosité**, le **clavier** et la **vidéo** (avec la position et la durée) s'y affichent aussi, à la place de sa bulle.

En **plein écran** (vidéo, jeu, présentation), rien ne s'affiche autour de l'encoche : ni volume, ni pochette, ni barres. Passer la souris dessus l'ouvre toujours, après une petite attente.

**Les réglages** se déroulent d'un clic sur l'icône de la barre des menus, même par-dessus une app en plein écran (clic droit : le petit menu). Un aperçu animé montre ce que change chaque ligne, et quatre **ambiances** règlent tout d'un coup : Tout, Musique, Travail, Discret.

**Pause café** : la tasse, à côté de la batterie, garde l'écran allumé jusqu'à ce que tu la coupes. Elle s'arrête aussi à l'alerte de batterie faible.

## Copies récentes, casque et volume

- **Copies récentes** (éteint au départ, onglet Essentiel) : tes 12 dernières copies, à reprendre d'un clic dans l'encoche ouverte. Elles restent en mémoire, jamais sur le disque, et s'effacent quand Lucarne se ferme. Ce que les gestionnaires de mots de passe marquent comme secret est ignoré. macOS peut demander ton accord pour lire le presse-papiers.
- **Casque et enceintes** : l'encoche dit quand ils se connectent, avec l'icône de tes AirPods et leur batterie (l'écouteur le plus vide, et le boîtier quand macOS le connaît). Le contour lumineux montre le niveau. Encoche ouverte, la batterie reste à côté de la date. Lucarne lit le chiffre que macOS affiche déjà dans son menu Bluetooth ; certains casques d'autres marques ne le donnent pas.
- **Musique en grand** : le volume du Mac et la lecture aléatoire sont dans la carte.

## Écran d'ambiance

**Quand rien ne joue**, il montre un paysage à l'heure qu'il est : aube, plein jour, couchant ou nuit, avec la vraie phase de la lune (et un peu de neige l'hiver). Les heures du soleil sont une moyenne pour la France : Lucarne ne demande pas où tu es.

La pochette remplit tout l'écran et vit avec la musique. Pour l'ouvrir : la flèche qui apparaît sur la pochette au survol, l'onglet **Ambiance** des réglages, ou un clic droit sur l'icône de la barre des menus. Trois styles :

- **Étirée** : la pochette prend toute la hauteur, ses bords se prolongent en miroir et ondulent. Quand macOS reconnaît un sujet, il se détache et passe devant l'heure ;
- **Encadrée** : la pochette au centre, sur elle-même en grand et floutée ;
- **Couleurs** : ses couleurs qui se mélangent, avec ton tourne-disque en géant.

Échap le ferme, espace met en pause, les flèches changent de morceau. Il peut s'ouvrir tout seul quand la musique joue et que tu ne touches plus au Mac. Il **ne verrouille pas** le Mac. Le découpage du sujet se fait sur ton Mac : rien n'est envoyé.

## Le reste

Chaque élément se coupe dans les réglages, et le panneau se réorganise : les cartes gardées se partagent toute la largeur (la musique seule passe en grand lecteur).

## Installer

Il faut macOS 14 ou plus récent et les outils Apple (`xcode-select --install`).

Dans le Terminal :

    git clone https://github.com/ydvv8cbm7r-png/lucarne.git ~/lucarne && bash ~/lucarne/install.sh

## Les pochettes vivantes

Sur l'écran d'ambiance (style « Étirée »), Lucarne regarde ce qu'il y a sur la pochette et l'anime : fumée, nuages, eau, flammes, néons et phares. La pochette reste d'un seul morceau : rien n'est découpé ni dédoublé. Tout est calculé sur ton Mac. Réglage « Pochette vivante » : Aucun, Calme, Vivant ou Intense.

Tu peux aussi donner ta propre vidéo à un album (mp4 ou mov) dans les réglages, onglet Ambiance : elle tourne en boucle à la place de la pochette. Elle est copiée dans `~/Library/Application Support/Lucarne/Vidéos`.

## Batterie

Tout se règle tout seul. Branché, Lucarne va à la vitesse de l'écran. Sur batterie :

- les barres, le disque et la lumière avancent ensemble, 20 fois par seconde (15 à partir de 20 % ou en mode économie d'énergie). macOS ne recompose l'écran qu'à ces moments-là, et les ouvertures restent fluides ;
- le son est écouté par gros paquets : le Mac se réveille moins souvent ;
- l'écran d'ambiance garde l'écran allumé 20 minutes après ton dernier geste, puis laisse le Mac s'endormir. La musique continue.

Sur batterie ou branché : rien ne tourne quand l'encoche est au repos, quand l'écran est éteint ou verrouillé, ou quand la fenêtre des réglages est derrière une autre app. Pendant une vidéo en plein écran, la fenêtre de Lucarne s'en va tout à fait ; elle revient quand la souris monte à l'encoche.

Réglage « Économie de batterie », onglet Général : « Jamais » garde la pleine vitesse sur batterie.

## Mettre à jour

Quand une version plus récente est publiée, un **point bleu** apparaît sur l'icône de la barre des menus, sur la roue dentée de l'encoche et sur la flèche des réglages. Rien ne s'installe sans ton clic.

Dans les réglages, clique sur la flèche en haut à droite (ou clic droit sur l'icône de la barre des menus, puis **Mettre à jour…**). L'app télécharge la dernière version de ce dépôt, la compile sur ton Mac, se remplace et redémarre ; compte une à deux minutes. En cas d'échec, l'ancienne version reste en place et le détail est dans `~/Library/Logs/Lucarne-maj.log`.

## Autorisations

Lucarne ne demande rien au démarrage.

| Quand | Autorisation | Pour quoi |
|---|---|---|
| Au premier morceau | Automatisation (Musique ou Spotify) | pochette, avancement, et les boutons quand tu cliques |
| Au premier morceau | Enregistrement du son système | faire bouger les barres au rythme (le son n'est pas enregistré) |
| Mon agenda | Calendriers | lire le prochain rendez-vous et prévenir avant |
| Miroir | Caméra | afficher l'image, seulement tant que l'encoche est ouverte |

Après une mise à jour, macOS les redemande : le script d'installation efface les anciennes, qui ne valent plus.

## Vie privée

Aucune mesure d'audience. Trois appels réseau seulement : toutes les trois heures environ, et à l'ouverture des réglages, Lucarne lit sur GitHub le numéro de la dernière version (ce qui se coupe avec « Prévenir des mises à jour ») ; quand Musique ne donne pas la pochette (souvent le cas d'un morceau en streaming hors bibliothèque), ou une trop petite, Lucarne envoie le titre, l'artiste et l'album à la recherche d'Apple (iTunes), puis à celle de Deezer si Apple ne trouve pas, et garde l'image sur ton Mac, ce qui se coupe dans les réglages ; et quand tu cliques sur « Mettre à jour », elle télécharge la dernière version depuis GitHub. Le son de la musique est analysé à la volée, jamais enregistré ni envoyé. L'image de la caméra n'est ni enregistrée ni envoyée. Le lien d'une réunion est cherché sur ton Mac, et ouvert seulement quand tu cliques sur « Rejoindre ». Sont enregistrés sur le Mac, et seulement là : les réglages, le minuteur en cours, les emplacements des fichiers posés, et deux journaux dans `~/Library/Logs` (la dernière mise à jour, et les démarrages et arrêts de la caméra, sans image).

## Limites de cette première version

- Le titre s'affiche pour Musique et Spotify, à partir du premier changement (lecture, pause, piste suivante). Il ne s'affiche pas pour une vidéo dans le navigateur.
- L'avancement n'apparaît pas pour un morceau dont le lecteur ne donne pas la durée (certaines radios).
- macOS continue d'afficher son propre indicateur de volume, en plus de celui de l'encoche.
- Si le son n'est pas accessible (autorisation refusée, macOS avant 14.2), les barres font une simple animation qui ne suit pas la musique.
- macOS peut signaler par un point violet que Lucarne écoute le son pendant la musique.
- L'animation autour de l'encoche recouvre un peu la barre des menus pendant la musique ; elle se coupe dans les réglages.
- Sur un écran sans encoche, Lucarne en dessine une au centre de la barre des menus.
- Le plein écran est repéré grâce à une fonction interne de macOS ; une future version de macOS pourrait la changer.

## Liaison avec Rebord

Depuis Rebord 0.9, les deux apps se parlent : Rebord annonce ses réglages, Lucarne les montre dans l'encoche, et Rebord garde sa bulle quand Lucarne ne peut pas (fermée, ouverte, ou en plein écran). Ça se coupe dans Rebord.

D'autres apps peuvent envoyer les mêmes annonces :

```swift
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("local.rebord.level"), object: nil,
    userInfo: ["kind": "brightness", "value": 0.6],   // volume, brightness ou keyboard ; de 0 à 1
    deliverImmediately: true)
// "local.rebord.video" : ["jumps": 3, "current": 65.0, "duration": 600.0]
```

## Désinstaller

Décoche « Ouvrir au démarrage », quitte Lucarne, puis mets `Lucarne.app` à la corbeille.
