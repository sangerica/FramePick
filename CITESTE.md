# FramePick: poze clare din videoclipuri

Aplicație Mac (Intel și Apple Silicon, macOS 13 sau mai nou).

## Cum o folosești
1. **Adaugă clipurile**: trage videoclipurile (sau un folder întreg) în fereastră, sau apasă ⌘I. Bifează clipurile bune, alege bucata din fiecare dacă vrei, apoi apasă **Analizează** (vezi „Preselecție” mai jos). Aplicația decodează fiecare cadru din bucata aleasă și măsoară claritatea, mișcarea și luminozitatea.
2. **Selectează automat**: alegi câte poze vrei, distanța minimă dintre ele, diversitatea și cât de mult penalizezi mișcarea, apoi apeși butonul.
3. **Verifică pozele**: dublu-click pe o poză o deschide mare.
   - `←` / `→`: un cadru înapoi sau înainte; cu `⇧`, 10 cadre.
   - `S`: sare la cadrul cel mai clar din ±1 secundă.
   - `↑` / `↓`: poza anterioară sau următoare.
   - Butonul **100%**: verifici claritatea la rezoluție maximă.
   - Barele de sub imagine arată claritatea cadrelor din jur (verde = cel mai clar). Click pe o bară sau pe o miniatură ca să schimbi cadrul.
4. **Culoare** (panoul din dreapta):
   - **Ton piele**: detectează fețele și aliniază nuanța pielii la o țintă. Pielea e protejată de efectele creative. Pe vectorscop, linia portocalie e linia pielii.
   - **Automat**: balans de alb, expunere (și după fețe), auto levels, contrast automat, auto color.
   - **Potrivire după pozele model**: pornește cu cele 3 poze model incluse; poți alege altele.
   - **Bază / HSL / Color grading / Detaliu**: control manual complet. Dublu-click pe un slider îl readuce la valoarea implicită.
   - Corecțiile doar pentru o poză se fac în **Editare** (vezi mai jos).
   - **Preseturi**: „Model Crăciun”, „Neutru”, plus salvarea și încărcarea propriilor look-uri.
5. **Export** (⌘E): bifezi oricâte preseturi de export.
   - Formate: JPEG, HEIC, PNG sau TIFF, în 8 sau 16 biți.
   - Spații de culoare: Rec.709, sRGB, Display P3, Adobe RGB, Rec.2020.
   - Dimensiune, decupaj (4:5, 1:1, 16:9…), subfolder și denumire.
   - **Superscale**: Lanczos (rapid) sau AI Real-ESRGAN (local, pe placa video).

Procesarea culorii se face în spațiu liniar Rec.709 / D65. Intrarea poate fi Rec.709, sRGB, Rec.2020 sau S-Log2/S-Log3 Sony.

Proiectul (clipuri, analiză, poze alese, editări) se salvează și singur (vezi „Salvare automată”); cu ⌘S îl salvezi unde vrei, cu ⌘O îl redeschizi.

## Compilare
```bash
./build.sh
```
Rezultatul este `build/FramePick.app` (universal). Ai nevoie de Command Line Tools (`xcode-select --install`).

## Mod rapid (un singur buton)

Pentru zilele grăbite: **⚡ Mod rapid** (sus, sau ⇧⌘R). Bifezi clipurile (și, dacă vrei, alegi bucata din fiecare), apoi în fereastră alegi câte poze, stilul, folderul și formatele și apeși **„Fă-mi pozele”**. Aplicația analizează, alege cele mai clare cadre din tot evenimentul, corectează automat expunerea, albul și pielea, pune stilul și exportă, fără alt click. La final: „Deschide folderul” sau „Vezi pozele / retușează” (poți corecta orice poză și exporta din nou). „Oprește” se poate apăsa oricând; analiza făcută rămâne salvată, deci a doua oară merge mult mai repede.

## Preselecție (ca să nu muncească laptopul degeaba)

- Când pui clipurile, **nu pornește nimic singur**.
- **Bifează** doar clipurile din care vrei poze. Click pe „Tot clipul” sub nume ca să alegi **doar bucata** care contează: început și sfârșit, cu poză la fiecare capăt. Restul clipului nu se mai citește deloc.
- Apasă **„Analizează N clipuri · m:ss video”**. Vezi dinainte câte minute de video urmează să citească.
- **Mod economic** (pornit implicit): câte un clip pe rând, cu prioritate mică. Merge mai încet, dar laptopul rămâne rece și poți lucra în paralel.
- **Oprește analiza** când vrei. Ce s-a terminat rămâne salvat.
- Un clip analizat o dată **nu se mai analizează niciodată**, nici dacă îl pui din nou în alt proiect (rezultatele stau în ~/Library/Application Support/FramePick/Analiza).

## Salvare automată

- Totul se salvează singur la câteva secunde (bara de jos arată „Salvat automat 18:42”) și la închiderea aplicației.
- Dacă ai salvat proiectul o dată cu ⌘S, și fișierul tău se ține la zi automat.
- La pornire, aplicația te întreabă „Continui de unde ai rămas?”.

## Editare (un mic Lightroom, simplu)

Dublu-click pe o poză din grilă sau butonul **Editare** de sus.

- **Auto**: șterge ce ai mutat tu și lasă doar corecțiile automate (expunere, alb, piele).
- **Stil**: un click schimbă aspectul tuturor pozelor (Model Crăciun, Crăciun cald, Noapte albastră, Natural, Alb-negru).
- **Lumină**: Luminozitate, Contrast, Zone luminoase, Zone întunecate.
- **Culoare**: Căldură, Tentă, Culori și **Pipeta**: dai click pe ceva alb sau gri și culorile se corectează.
- **Fețe**: Lumină pe fețe și Netezire piele. Fețele se găsesc singure.
- **Decupare**: alegi formatul (4:5, 1:1, 16:9…), tragi de cadru ca să-l muți, de colț ca să-l mărești, și poți îndrepta poza (sau „Îndreaptă automat”).
- **Înainte/după**: „Împărțit” (tragi de linia din mijloc) sau „Alăturat”.
- **⌘Z / ⇧⌘Z**: anulează / refă, pe fiecare poză.
- **Copiază / Lipește / Aplică la toate pozele**: aceleași setări pe alte poze; fiecare își păstrează decupajul și corecțiile automate.
- Dublu-click pe un slider îl pune înapoi la 0. ↑/↓ trec la poza anterioară/următoare.

### Culoare avansată (pentru cine vrea control fin)

Secțiunea **Culoare avansată** din panoul de editare stă închisă; o deschizi doar când ai nevoie. Are patru file:

- **Roți**: Umbre, Tonuri medii, Lumini și Global. Tragi punctul spre o culoare ca s-o adaugi în zona aceea (de ex. albastru în umbre, auriu în lumini). Sliderul de sub fiecare roată face zona mai întunecată sau mai luminoasă. Dublu-click golește roata.
- **Culori**: alegi una din cele 8 culori (sau dai click direct pe poză, de ex. pe costumul Moșului) și îi schimbi nuanța, saturația și luminozitatea. Pielea e protejată automat.
- **Curbă**: Lumină / Roșu / Verde / Albastru. Click pe linie adaugă un punct, tragi de el, îl tragi afară ca să-l ștergi. Sau alegi o formă gata făcută (Contrast ușor, Mat (film)…).
- **Piele**: nuanță (mai galben ↔ mai roz), saturație și luminozitate doar pentru piele.

**Salvează ca stil…**: culorile pozei devin un stil nou cu numele tău. Se pune pe toate pozele și apare la „Stil”, cu un omuleț, și în proiectele viitoare. Click dreapta pe el ca să-l ștergi.

### Un grup de poze: selectezi, editezi, exporți

- În grilă: **⌘-click** adaugi o poză la grup, **⇧-click** iei un șir întreg. Sau **„Selectează asemănătoare cu poza curentă”**: aceeași expunere (la fel de luminoase/întunecate), aceeași lumină/culoare, cu fețe, fără fețe, același clip, același moment (±30 s), deja editate, needitate.
- **„Editează-le împreună”**: tot ce muți în editor (lumină, culoare, culoare avansată, pipetă, decupaj, Auto) se pune pe **toate pozele din grup** deodată. Sus scrie „Editezi 12 poze deodată”; „Doar poza asta” iese din grup. ⌘Z anulează pe tot grupul.
- **„Exportă doar selecția”**: exportul scrie numai pozele din grup (în fereastra de export alegi „Toate pozele bifate” sau „Doar selecția”).
- Asemănarea se măsoară pe cadrele needitate, deci editările de dinainte nu încurcă.

### Aceleași setări pe toate pozele și export în bloc

- **Aplică la toate pozele** copiază tot (inclusiv culoarea avansată) pe toate pozele. Fiecare își păstrează decupajul și corecțiile automate de expunere și alb, așa că pozele din lumini diferite ies la fel de bine.
- Sau alegi un **Stil**: se aplică instant tuturor pozelor.
- **Exportă tot** (sau ⌘E) scrie dintr-o dată toate pozele bifate, în toate formatele bifate (de ex. JPEG pentru client + Instagram 4:5 + TIFF pentru print), fiecare în subfolderul lui.
