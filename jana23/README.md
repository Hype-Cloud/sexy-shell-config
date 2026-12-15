# JANA 23 – narozeninová hledačka

Jeden soubor `index.html`, bez internetu a bez instalace čehokoli.

## Úprava nápověd, kódů a textů

Otevři `index.html` v textovém editoru a najdi blok `const CONFIG = { … }` na začátku `<script>`.
U každého dárku v poli `gifts` uprav:

- `hint` – nápověda k úkrytu (teď jsou tam zástupné texty „✏️ Zástupná nápověda…“, **všechny přepiš**),
- `code` – čtyřmístný kód na papírku (v uvozovkách, třeba `"0628"`),
- `title`, `text`, `note`, `finePrint`, `button` – texty po nalezení,
- `screen` / `animation` / `delay` – typ obrazovky a efekty (popis je v komentáři nad konfigurací).

Pořadí dárků = pořadí v poli `gifts`. Uložený postup je vázaný na `storageKey`; když ho změníš, hra začne od začátku.

## Spuštění na Macu

```bash
cd cesta/ke/složce/jana23
python3 -m http.server 8000
```

IP adresa Macu ve Wi-Fi:

```bash
ipconfig getifaddr en0
```

(Když nic nevypíše, zkus `en1`.)

## Otevření na iPhonu

1. iPhone musí být ve stejné Wi-Fi jako Mac.
2. V Safari otevři `http://<IP-Macu>:8000`, např. `http://192.168.1.23:8000`.
3. Když se macOS zeptá, jestli povolit příchozí spojení pro Python, dej **Povolit**.
4. Volitelně: Sdílet → Přidat na plochu, ať to vypadá jako aplikace.

Postup se ukládá v Safari (localStorage) pro danou adresu. Používej pořád stejnou adresu a nech
server běžet celou dobu hry. Pokud se IP Macu změní, postup se „ztratí“ (dá se dohnat v debug režimu).

## Testovací režim

`http://<IP-Macu>:8000/?debug=1` – vlevo dole tlačítko 🛠 Debug: přehled kódů, skoky na libovolnou
etapu, Zpět/Dál a reset postupu. Bez `?debug=1` nic z toho vidět není.

Před předáním: otevři v debug režimu, dej **Reset postupu**, a pak Janě pošli adresu **bez** `?debug=1`.

## Dárky a kódy

| # | Dárek | Kód |
|---|-------|-----|
| 1 | Adaptér na SD kartu | 4817 |
| 2 | Koště (falešný dárek) | 2093 |
| 3 | SD karta | 7352 |
| 4 | Čokoláda (falešné finále) | 0628 |
| 5 | Baterie do foťáku | 5174 |
| 6 | Digitální foťák (hlavní dárek) | 9461 |
| 7 | Kupon na nabíječku (bonus) | 3806 |
