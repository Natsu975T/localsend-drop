# LocalSendDrop

_[English](README.md)_

Plugin per **Dux Shell** (DMS): trascini file o cartelle sull'**isola** al centro della barra
superiore e si apre la scheda **LocalSend** della dashboard: scegli un dispositivo, confermi e
segui il trasferimento. Dalla stessa scheda, e da una card della panoramica, **ricevi** file
con conferma. Funziona con la normale app LocalSend su Android, iOS, Windows, macOS e Linux.

## Come funziona

```
Dux Shell                                   localsend-dropd (servizio utente)
 plugin localSendDrop ─ socket Unix ─────▶  ricerca: multicast 224.0.0.167:53317 + scansione HTTP /24
  zona di rilascio      JSON per riga        invio: protocollo LocalSend v2 (prepare-upload / upload / cancel)
  sull'isola                                 ricezione: server HTTPS su 53317, conferma per ogni richiesta
  scheda dashboard: invio + ricezione
  card panoramica: stato, richieste in arrivo, avanzamento
```

- **Frontend** (`plugin/`), plugin *composite*:
  - `DropZone.qml` (widget della barra, senza icona): aggiunge una `DropArea` al centro della
    finestra della barra, sopra l'isola. Reagisce solo al trascinamento, quindi clic e hover
    arrivano all'isola come prima. Durante il trascinamento l'isola si colora con
    `Theme.primary`, che segue tema e sfondo. Al rilascio apre la dashboard sulla scheda
    `plugin_localSendDrop`. Accetta solo file locali: gli altri trascinamenti arrivano ai
    widget sotto. Nelle versioni di Dux Shell con `pillDropAction` (successive alla 2.1.2)
    compare invece una piccola pill LocalSend nella barra, che riceve i file e apre la scheda
    con un clic; sulla barra non viene sovrapposto nulla.
  - `LocalSendTab.qml`: scheda della dashboard (invio a sinistra, ricezione a destra).
  - `LocalSendCard.qml`: card della panoramica; accetta anche file trascinati sopra.
  - I file rilasciati passano tra i componenti con `PluginService.setGlobalVar`.
  Nessuna logica di rete nel QML.
- **Backend** (`backend/localsend_dropd.py`): Python 3, solo libreria standard. Implementa il lato
  mittente e il ricevitore del [protocollo ufficiale LocalSend v2](https://github.com/localsend/protocol).
  Ricezione: server HTTPS sulla porta 53317, salva in `~/Scaricati` (`receive_dir`), chiede
  conferma per ogni richiesta (dashboard o notifica), non sovrascrive mai (`nome (1).ext`).
  Se l'app LocalSend è aperta le lascia la porta e riprende quando la chiudi.
  Si spegne dall'interruttore nella scheda o con `lsdrop receive off`.
- **IPC**: vedi [IPC.md](IPC.md). Versionata: plugin e backend si controllano a vicenda.
- **Identità TLS**: i ricevitori LocalSend chiedono un certificato al mittente (TLS mutuo) e lo
  confrontano con il fingerprint annunciato. Il backend ne genera uno con `openssl` al primo avvio.

## File installati

| Cosa | Dove |
|---|---|
| backend + `lsdrop` | `~/.local/lib/localsend-drop/`, link in `~/.local/bin/lsdrop` |
| servizio | `~/.config/systemd/user/localsend-dropd.service` |
| plugin | `~/.config/dms/plugins/localSendDrop/` (copia) |
| configurazione | `~/.config/localsend-drop/config.toml` (tua, mai sovrascritta) |
| identità TLS | `~/.local/share/localsend-drop/identity/` |
| impostazioni del servizio | `~/.local/share/localsend-drop/settings.json` (scritte dalla pagina impostazioni) |
| impostazioni del plugin | `~/.config/dms/plugin_settings.json` (gestite da DMS) |

Le opzioni si cambiano da **Impostazioni → Plugin → LocalSend Drop**: nome del dispositivo,
ricezione, cartella di destinazione, notifiche, tempo per rispondere, ricerca nella rete,
indirizzi aggiuntivi, zona di rilascio sull'isola (attiva e larghezza). La pagina mostra anche se
il servizio è attivo e permette di riavviarlo. Le opzioni del servizio si applicano subito e hanno
la precedenza su `config.toml`, che non viene mai riscritto; il tasto di ripristino accanto a
un'opzione torna al valore di `config.toml` o a quello predefinito. Da terminale:
`lsdrop settings`, `lsdrop set alias '"Il mio PC"'`, `lsdrop reset alias`.

## Installazione / ripristino dopo una reinstallazione

Requisiti: `python` ≥ 3.11, `openssl`, systemd, Dux Shell ≥ 2.1.0.

```fish
git clone <url-del-tuo-repo> ~/Progetti/localsend-drop
cd ~/Progetti/localsend-drop
./bootstrap.sh install
./bootstrap.sh add-to-bar
```

`add-to-bar` attiva la zona di rilascio sull'isola: aggiunge il widget (invisibile) in testa
alla sezione destra della barra, che viene creata anche in modalità isola. È l'unica modifica a
`~/.config/dms/settings.json` e ne fa prima una copia (`settings.json.bak-localsenddrop-*`).
Poi aggiungi la card alla panoramica: matita → Aggiungi widget → LocalSend.

## Aggiornamento

```fish
cd ~/Progetti/localsend-drop; git pull; ./bootstrap.sh update
```

Se l'aggiornamento aggiunge o toglie file QML, lo script lo segnala: serve `dms restart`.

## Rimozione

```fish
./bootstrap.sh uninstall
```

Toglie plugin, servizio, backend e il widget dalla barra. Lascia configurazione e identità TLS
(`~/.config/localsend-drop`, `~/.local/share/localsend-drop`).

## Controlli e test

```fish
./bootstrap.sh status      # requisiti, versioni, servizio, processi, dispositivi
lsdrop devices --scan      # dispositivi trovati
lsdrop send "Pixel 8" foto.jpg cartella/
journalctl --user -u localsend-dropd -f
./bootstrap.sh test        # test end-to-end contro il ricevitore ufficiale localsend-cli
```

I test usano un socket, una cartella e un'identità temporanei, quindi non toccano il servizio
installato.

## Problemi noti

- **Nessun dispositivo trovato**: stessa rete Wi-Fi? Alcune reti (ospiti, aziendali) isolano i
  dispositivi. Aggiungi l'IP in `static_hosts` nel `config.toml`, oppure prova
  `lsdrop add 192.168.1.50`.
- **Firewall**: per inviare servono solo connessioni in uscita. Per essere visti
  dall'app LocalSend la porta 53317 UDP deve accettare il multicast in entrata.
- **Cartelle**: i nomi vengono inviati con il percorso (`cartella/sub/file`), come fa
  `localsend-cli`. È il ricevitore a decidere se ricreare le cartelle o salvare i file in piano.
- **La card non compare da sola**: DMS non aggiunge card alla panoramica. Matita → Aggiungi
  widget → LocalSend.
- **Ricezione "porta usata da un altro programma"**: un altro server occupa la 53317 TCP.
- Per ricevere, la porta 53317 TCP deve essere aperta in entrata nel firewall.

## Compatibilità con gli aggiornamenti di Dux Shell

Il core di DMS non viene mai modificato. Il plugin dichiara `requires_dms` e controlla
all'avvio che il servizio sia installato (`startupCheck`). La zona di rilascio si appoggia
alla finestra della barra (`Window.window.contentItem`) e apre la dashboard con
`PopoutService.openDankDash`: se un aggiornamento li cambiasse, scheda e card restano
utilizzabili e i file si possono trascinare direttamente sulla card.
