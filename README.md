# FramePick

Aplicație nativă pentru Mac (Intel și Apple Silicon) care scoate poze clare din videoclipuri: analizează clipurile, alege automat cadrele fără blur, le colorează (Rec.709 / D65, cu protecția tonului de piele) și le exportă în mai multe formate.

*A native macOS app (Intel + Apple Silicon) that pulls sharp stills out of video clips: it finds frames without motion blur, grades them (Rec.709 / D65, skin-tone aware) and exports them in many formats.*

## Ce face

- Analizează doar bucățile bifate din clipuri (mod economic, rezultate salvate).
- Alege automat cele mai clare cadre din tot evenimentul; o poză cu blur se înlocuiește cu un cadru vecin.
- Corectează automat expunerea, albul și pielea; potrivește culorile după poze model.
- Editor simplu (un mic Lightroom) plus culoare avansată: roți, culori, curbă, piele.
- Grupuri de poze: selectezi asemănătoare, le editezi împreună, le exporți.
- Mod rapid: un singur buton care analizează, alege, colorează și exportă.
- Export JPEG / TIFF 16-bit / PNG / HEIC, decupaje (Instagram 4:5 etc.), spații de culoare, superscale AI.
- Salvare automată și recuperare.

Ghidul complet de folosire, în română: [CITESTE.md](CITESTE.md).

## Instalare

Descarcă `FramePick-x.y.z.dmg` din [Releases](https://github.com/sangerica/FramePick/releases), deschide-l și trage FramePick în Applications. La prima pornire: click dreapta pe aplicație → Deschide → Deschide. Dacă macOS tot nu o lasă: Setări sistem → Confidențialitate și securitate → „Deschide oricum”. Întreabă pentru că aplicația nu e semnată cu un certificat Apple plătit. Installer-ul include și Real-ESRGAN pentru superscale (vezi [THIRD-PARTY.md](THIRD-PARTY.md)).

## Compilare

Ai nevoie de Command Line Tools for Xcode (`xcode-select --install`), macOS 13 sau mai nou.

```bash
./build.sh
```

Rezultatul e `build/FramePick.app` (universal: x86_64 + arm64). Installer-ul `.dmg` îl faci cu `./make-installer.sh`.

## Superscale AI (opțional)

Superscale-ul AI folosește [Real-ESRGAN ncnn Vulkan](https://github.com/xinntao/Real-ESRGAN) (BSD-3-Clause), care nu e inclus în repo. Descarcă arhiva pentru macOS din paginile de release ale proiectului și pune executabilul și modelele așa:

```
Resources/esrgan/realesrgan-ncnn-vulkan
Resources/esrgan/models/realesrgan-x4plus.param
Resources/esrgan/models/realesrgan-x4plus.bin
```

Fără ele, aplicația merge normal; doar exporturile cu superscale AI nu sunt disponibile.

## Poze model

Pune pozele model implicite (JPEG/PNG/HEIC/TIFF) în `Resources/References/`, sau alege-le din aplicație.
