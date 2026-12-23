# OpenQiara App

Application mobile Android dédiée au pilotage du matériel d'alarme Qiara équipé du firmware personnalisé [OpenQiara](https://github.com/Caligone/openqiara).

## Objectif

Reconstruire un écosystème simple et accessible à tous afin de remettre en service son matériel Qiara.

Pour une remise simple du métériel, les étapes minimums sont à date :
* Installation d'**OpenQiara** sur la caméra.
* Installation de l'application mobile **OpenQiara App** sur le smartphone.
* Configuration du réseau du domicile : **redirection du port** openqiara dans la box opérateur et mise en place d'une **IP fixe** ou d'un **dynDNS**

Pour un déploiement plus avancé, OpenQiara offre toute sa flexibilité avec des interfaces permettent d'intégrer le matériel à des plateformes domotiques telles que **Home Assistant** ou **HomeKit**.


## Design

L'application repose sur le design du portail web embarqué d'OpenQiara pour une expérience utilisateur cohérente.


## Statut

⚠️ **Alpha — pas prêt pour la production**
L'application est en phase de développement. Il reste des fonctions importantes à développer ou à améliorer :
- sécurité : cf ci dessous
- systeme de notifications : implémentation basique dans cette 1ere version
- simplification du paramétrage du réseau
- Portage sur IOS

⚠️ **Important** : l'utilisation de l'application mobile en dehors du réseau local (en 4G/5G, par exemple) nécessite d'exposer les interfaces de la caméra openqiara (API, HLS, portail web) sur Internet. Bien que l'application impose la définition d'un mot de passe à la première connexion, les communications s'effectuent en HTTP : vos identifiants transitent donc en clair et peuvent être interceptés. En utilisant cette application, vous reconnaissez et acceptez ce **risque de sécurité**. Pour en savoir plus, consultez https://github.com/Caligone/openqiara/blob/master/SECURITY.md

## Application mobile
[Télécharger la dernière version (pré-release)](https://github.com/phil4git/openqiara_appmobile/releases/download/v0.05/openqiara_app_v0.05_alpha.apk)


## Ecrans

<img width="270" height="585" alt="Screenshot_20261221_115957" src="https://github.com/user-attachments/assets/3fb075dc-2963-4413-a14b-716ed3d4bafc" />
<img width="270" height="585" alt="Screenshot_20261221_120032" src="https://github.com/user-attachments/assets/276d3248-8e61-46c5-9032-88fabb2c39df" />
<img width="270" height="585" alt="Screenshot_20261223_112752" src="https://github.com/user-attachments/assets/ff548f22-50c2-48da-a65b-614494685ad0" />
<img width="270" height="585" alt="Screenshot_20261221_120054" src="https://github.com/user-attachments/assets/9698f4ce-1c14-401a-9eff-92fd81257280" />
<img width="270" height="585" alt="Screenshot_20261221_123855" src="https://github.com/user-attachments/assets/2950649a-21ad-405c-a2e3-db2b8cec7dbc" />
<img width="270" height="585" alt="Screenshot_20261222_112438" src="https://github.com/user-attachments/assets/2fc0825e-b0d4-40b6-b5d6-0c01973c82b7" />







