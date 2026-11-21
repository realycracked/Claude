# Simulateur Roblox (tests automatiques sans Studio)

Ce dossier exécute **le vrai code du jeu** (`src/`) dans LuaJIT, avec une imitation des API
Roblox, et joue une partie complète pour vérifier que tout fonctionne. Il ne remplace pas un
test dans Studio, mais il attrape en quelques secondes les erreurs Lua, les régressions de
gameplay et les erreurs que Roblox signalerait (mauvais type de propriété, nom d'Enum inexistant,
séquence de particules invalide, attribut non supporté, donnée non sauvegardable).

## Lancer

```
python3 -m pip install lupa          # une seule fois
python3 tools/simulateur/run.py      # les 4 variantes, environ 30 secondes
python3 tools/simulateur/run.py default
```

Code de sortie 0 = tout est passé. Chaque vérification affiche `OK` ou `ÉCHEC`, et toute erreur
Lua levée par un script du jeu est affichée avec sa trace (`ERREUR`).

## Ce qui est joué (`scenario.lua`)

1. Démarrage du serveur : map, barrière, nuages, décor, slimes ; troncs verticaux, racines qui
   descendent, yeux des slimes à l'avant, barrière à l'intérieur du sol.
2. Arrivée d'un joueur : profil, leaderstats, interface, épée soudée à la main et orientée vers
   l'avant, ressoudée si la main est remplacée.
3. Combat : clic maintenu sur des slimes faibles, argent gagné, cadence et portée vérifiées par
   le serveur, attaques forgées ignorées, réapparition des slimes.
4. Tapis : œufs qui avancent, achat refusé de loin, accepté de près, prix débité, compagnon qui
   suit, œufs non achetés qui disparaissent.
5. Compagnons : 18 combinaisons d'œufs, « Équiper les meilleurs », limite de 3, attaques
   automatiques en combat seulement.
6. Boutique, effets, inventaire, vente, Home.
7. Rangs et paliers de DPS : 6 œufs au rang maximum, dégâts par coup = DPS × intervalle.
8. Interface : chaque panneau, onglet et bouton cliqué, confirmation de vente, mise à l'échelle.
9. Multijoueur : récompense du Boss partagée 75 % / 25 %, une seule récompense par mort,
   un même œuf acheté une seule fois, requêtes forgées refusées.
10. Sauvegarde : déconnexion, reconnexion, panne du DataStore (sauvegarde désactivée),
    fermeture du serveur.

## Variantes

| Variante | Ce qu'elle change |
| --- | --- |
| `default` | réglages du dépôt |
| `styles` | arbres A à E, tronc tordu, œufs facettés |
| `external` | modèles d'arbres et d'œufs importés (`Assets`), tronc lisse, œufs en blocs |
| `mobile` | écran tactile (bouton ATTAQUE, doigt qui glisse), toutes les icônes renseignées, œufs deux tons |

## Limites

Un seul DataModel est partagé entre le serveur et le client local (le réseau est simulé par
copie des valeurs). Le rendu, la physique, le streaming et les noms de propriétés en écriture
ne sont pas vérifiés : pour cela, tester dans Studio (`docs/02-etapes-et-tests.md`).
