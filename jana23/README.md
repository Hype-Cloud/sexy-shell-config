# JANČA 23 – narozeninová hledačka

Jeden soubor `index.html`, bez internetu a bez instalace čehokoli.

## Úprava nápověd, kódů a textů

Otevři `index.html` v textovém editoru a najdi blok `const CONFIG = { … }` na začátku `<script>`.
U každého dárku v poli `gifts` uprav:

- `hint` – nápověda k úkrytu,
- `code` – čtyřmístný kód na papírku (v uvozovkách, třeba `"0628"`),
- `title`, `text`, `note`, `finePrint`, `button` – texty po nalezení,
- `screen` / `animation` / `delay` – typ obrazovky a efekty (popis je v komentáři nad konfigurací).

Poslední dárek (kupon, `screen: "final"`) po zadání kódu rovnou otevře závěrečnou obrazovku
s velkou „23“, fotkou, přáním a konfetami. Fotka je vložená přímo v `index.html`
(řádek `const FINAL_PHOTO = …`).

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

## Reset postupu

Na závěrečné obrazovce je dole nenápadné tlačítko **↺ Začít znovu** (ťuknout dvakrát) – smaže postup a vrátí hru na úvod.

## Testovací režim

`http://<IP-Macu>:8000/?debug=1` – vlevo dole tlačítko 🛠 Debug: přehled kódů, skoky na libovolnou
etapu, Zpět/Dál a reset postupu. Bez `?debug=1` nic z toho vidět není.

Před předáním: otevři v debug režimu, dej **Reset postupu**, a pak Janě pošli adresu **bez** `?debug=1`.

## Dárky, úkryty a kódy

| # | Dárek | Úkryt | Nápověda | Kód |
|---|-------|-------|----------|-----|
| 1 | Adaptér na SD kartu | trouba v kuchyni | Začni tam, kde se u mě věci pečou. Neboj, je vypnutá. Snad. | 3592 |
| 2 | Koště (falešný dárek) | chodba | Kam u nás odklízíme všechno, co zrovna překáží? A kde to pak taky zůstane. | 2003 |
| 3 | SD karta | komoda | Ten kus nábytku, se kterým jsme se spolu tak nadřeli při stěhování. Zkus šuplíky. | 8264 |
| 4 | Čokoláda (falešné finále) | lednice | Místo, kde nikdy nic není. A to, co tam je, je stejně zkažené. | 0941 |
| 5 | Baterie do foťáku | pravý noční stolek | U postele jsou dva stolky. Hledej v tom, co je víc spicy. | 6357 |
| 6 | Digitální foťák (hlavní dárek) | půda | Výš už to v tomhle bytě nejde. Bez velké pomůcky se tam ale nedostaneš. | 1712 |
| 7 | Kupon na nabíječku (bonus, otevře závěr s fotkou) | pod polštářem v posteli | Tam, kde dnešní den skončí. Než si lehneš, nadzvedni polštář. | 4078 |

Papírek s kódem dej vždy přímo k dárku. Kupon schovej až ve chvíli, kdy Jana odejde z ložnice
(po baterii), ať ho nenajde dřív.
