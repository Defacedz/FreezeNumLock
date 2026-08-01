# FreezeNumLock

**Bloquez Verr Num en position active sous Windows — la touche ne pourra plus jamais le désactiver.**

*Read this in [English](README.md).*

![Plateforme](https://img.shields.io/badge/plateforme-Windows%2010%20%7C%2011-0078D6)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE)
![Licence](https://img.shields.io/badge/licence-MIT-green)

## Le problème

Vous utilisez le pavé numérique pour taper des chiffres. Toujours. Mais Verr Num est une bascule, et tôt ou tard quelque chose la désactive — une touche effleurée, un jeu, un redémarrage, un commutateur KVM. Vous ne le remarquez que dix minutes plus tard, quand les chiffres sont devenus des flèches et Origine/Fin.

Windows propose un réglage pour l'état au démarrage, mais rien pour neutraliser la touche elle-même. FreezeNumLock fait les deux.

## Ce que fait le script

Deux modifications, appliquées ensemble :

| # | Modification | Emplacement dans le registre |
|---|--------------|------------------------------|
| 1 | Verr Num est activé **au démarrage et à chaque ouverture de session** | `InitialKeyboardIndicators` = `2147483650` dans `HKEY_USERS\.DEFAULT` et dans chaque profil utilisateur chargé |
| 2 | La touche Verr Num **ne répond plus du tout** | `Scancode Map` dans `HKLM\SYSTEM\CurrentControlSet\Control\Keyboard Layout`, le scancode `0x45` étant remappé vers rien |

La modification 1 ne suffit pas seule — elle ne fixe que l'état au démarrage, donc une touche effleurée casse tout en cours de session. C'est la modification 2 qui rend le réglage définitif.

Rien n'est installé, rien ne tourne en arrière-plan, aucune tâche planifiée, aucun service. Le script écrit deux valeurs de registre et se termine.

## Installation

### Option 1 — Téléchargement (recommandé)

1. Cliquez sur **Code → Download ZIP** en haut de cette page.
2. Extrayez le dossier n'importe où (Bureau, Documents, peu importe).
3. Windows marque les fichiers venus d'Internet, ce qui peut faire refuser leur exécution à PowerShell. Clic droit sur `FreezeNumLock.ps1` → **Propriétés** → cocher **Débloquer** → OK. Ou, depuis PowerShell :

   ```powershell
   Unblock-File .\FreezeNumLock.ps1
   ```

4. Double-cliquez sur **`FreezeNumLock.bat`**.

### Option 2 — Clone

```powershell
git clone https://github.com/Defacedz/FreezeNumLock.git
cd FreezeNumLock
.\FreezeNumLock.ps1 -Action Status
```

Les fichiers clonés ne sont pas marqués comme téléchargements web : rien à débloquer.

## Utilisation

Double-cliquez sur **`FreezeNumLock.bat`** et choisissez dans le menu :

```
  1  Freeze     - force Num Lock on, freeze the key
  2  Unfreeze   - undo everything
  3  Status     - show the current state
  Q  Quit
```

Ou pilotez le script directement depuis PowerShell :

```powershell
.\FreezeNumLock.ps1 -Action Install     # bloquer
.\FreezeNumLock.ps1 -Action Uninstall   # débloquer
.\FreezeNumLock.ps1 -Action Status      # simple rapport, ne modifie rien
```

`Install` et `Uninstall` demandent des droits administrateur — le script déclenche lui-même l'invite UAC, inutile d'ouvrir une console élevée à la main. `Status` est en lecture seule et fonctionne sans élévation.

**Un redémarrage est nécessaire** après un blocage ou un déblocage : le pilote clavier ne lit le Scancode Map qu'au démarrage. En attendant, la touche continue de fonctionner normalement.

Exemple de sortie :

```
  Current state
  -------------
  Num Lock right now:                ON
  Num Lock key frozen:               YES
  Other key remappings present:      none

  Startup state per profile:
    .DEFAULT                                   forced ON (2147483650)
    S-1-5-21-1234567890-...                    forced ON (2)
```

> L'interface du script est en anglais.

## Bon à savoir

- **Cela concerne tous les claviers de la machine.** Le Scancode Map s'applique à l'échelle du système, pas par périphérique. Le clavier intégré d'un portable perd lui aussi sa touche Verr Num. Pour ne neutraliser la touche que sur un clavier précis, passez plutôt par le logiciel du fabricant (Cooler Master MasterPlus+, Logitech G HUB, ASUS Armoury Crate…).
- **Les remappages existants sont préservés.** Le script analyse le Scancode Map en place et y fusionne son entrée, au lieu d'écraser la valeur. Si vous aviez déjà remappé Verr Maj ou autre chose, cela survit — et le déblocage ne retire que l'entrée Verr Num.
- **Une sauvegarde est écrite** dans `backup\ScancodeMap.original.txt` au premier blocage, avec la valeur brute exactement telle qu'elle a été trouvée.
- **Verr Num est activé avant que la touche ne soit gelée**, pour éviter de se retrouver coincé avec une touche morte et l'état désactivé.
- **Filet de sécurité.** Si Verr Num finit malgré tout désactivé alors que la touche est gelée, ouvrez le clavier visuel (`osk.exe`) et cliquez sur Verr Num. Le réglage de démarrage le réactive aussi au prochain redémarrage.

## Fonctionnement du Scancode Map

La valeur `Scancode Map` est un bloc binaire lu une seule fois par le pilote clavier au démarrage :

```
00 00 00 00   version d'en-tête
00 00 00 00   drapeaux d'en-tête
02 00 00 00   nombre d'entrées (remappages + terminateur)
00 00 45 00   remappage : scancode 0x45 (Verr Num) -> 0x0000 (rien)
00 00 00 00   terminateur
```

Chaque remappage tient sur quatre octets, en little-endian : les deux premiers portent le nouveau scancode, les deux derniers l'original. Remapper une touche vers `0x0000` la désactive. C'est un mécanisme Windows documenté, ni bidouille ni hook.

## Suppression manuelle

Pour tout annuler sans passer par le script :

```powershell
# Restaurer la touche Verr Num (supprime TOUS les remappages, y compris les vôtres)
Remove-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layout' -Name 'Scancode Map'

# Restaurer le comportement par défaut au démarrage
Set-ItemProperty 'Registry::HKEY_USERS\.DEFAULT\Control Panel\Keyboard' `
  -Name InitialKeyboardIndicators -Value '2147483648' -Type String
```

Les deux commandes exigent une console PowerShell élevée, suivie d'un redémarrage. Préférez `-Action Uninstall`, qui ne retire que sa propre entrée.

## Configuration requise

Windows 10 ou 11, Windows PowerShell 5.1 (livré avec Windows). Aucune dépendance, aucun .NET à installer, aucun droit administrateur pour `Status`.

## Licence

MIT — voir [LICENSE](LICENSE).
