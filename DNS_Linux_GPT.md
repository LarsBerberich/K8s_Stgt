Alles klar, Lars — hier kommt die **konkrete, saubere Anleitung**, wie du **dnsmasq** so einrichtest, dass es **DNS + DHCP** zuverlässig und ordentlich betreibt.  
Ich halte es **klar, praxistauglich und Debian‑13‑konform**.

---

# 🔧 Grundidee: Was dnsmasq für dich übernimmt
Dnsmasq kann gleichzeitig:

- **DNS‑Server** (Caching + Forwarding)  
- **DHCP‑Server**  
- **Optionale statische Hostnamen**  
- **Reverse‑Lookups für lokale Geräte**

Da dein **DHCP bereits läuft**, konzentrieren wir uns jetzt auf die **DNS‑Konfiguration**.

---

# ✅ Minimal notwendige Einstellungen für einen ordnungsgemäßen DNS‑Betrieb

## 1) dnsmasq‑Konfiguration öffnen
```bash
sudo nano /etc/dnsmasq.conf
```

---

## 2) Lokale Domain setzen
```ini
domain=home.lan
```
→ Ersetzt *home.lan* durch deine interne Domain.

---

## 3) DNS‑Server aktivieren (Caching + Forwarding)
```ini
domain-needed
bogus-priv
no-resolv
server=1.1.1.1
server=8.8.8.8
cache-size=1000
```

**Erklärung:**
- `domain-needed` → Keine DNS‑Anfragen ohne Punkt ins Internet schicken  
- `bogus-priv` → Private IP‑Reverse‑Lookups nicht ins Internet  
- `no-resolv` → dnsmasq ignoriert /etc/resolv.conf  
- `server=` → Upstream‑DNS‑Server  
- `cache-size=` → DNS‑Cache für schnellere Antworten

---

## 4) DHCP‑Optionen mit DNS verknüpfen
Damit Clients **dnsmasq als DNS‑Server** nutzen:

```ini
dhcp-option=option:dns-server,192.168.1.1
dhcp-option=option:domain-name,home.lan
```

→ IP anpassen auf die Adresse deines Servers.

---

## 5) Lokale Hostnamen definieren (optional, aber sinnvoll)
```ini
address=/nas.home.lan/192.168.1.20
address=/router.home.lan/192.168.1.1
```

---

## 6) Reverse‑DNS für dein Netz aktivieren
```ini
local=/home.lan/
expand-hosts
```

**expand-hosts** sorgt dafür, dass Hostnamen aus `/etc/hosts` automatisch die Domain bekommen.

---

## 7) dnsmasq neu starten
```bash
sudo systemctl restart dnsmasq
```

---

# 🧪 Funktionstest

## DNS‑Auflösung testen
```bash
dig @192.168.1.1 google.com
```

## Lokale Namen testen
```bash
dig @192.168.1.1 nas.home.lan
```

## Reverse‑Lookup testen
```bash
dig -x 192.168.1.20
```

---

# 🔍 Möchtest du eine fertige dnsmasq.conf?
Ich kann dir eine **komplett fertige, optimierte Konfiguration** erstellen — dafür brauche ich:

- deinen IP‑Bereich (z. B. 192.168.1.0/24)  
- die IP deines Servers  
- deine interne Domain  
- optionale Hostnamen (NAS, Router, Server, Drucker)

Wenn du willst, erstelle ich dir die Datei sofort.