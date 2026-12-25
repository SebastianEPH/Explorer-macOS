<div align="center">

<img src="docs/img/icono.png" width="112" alt="Icono de Explorer">

# Explorer

**El explorador de archivos que le falta al Mac: el diseño de macOS con la comodidad de Windows.**

[![Versión](https://img.shields.io/github/v/release/SebastianEPH/Explorer-macOS?label=versi%C3%B3n&color=2f6fed)](https://github.com/SebastianEPH/Explorer-macOS/releases/latest)
![macOS 15+](https://img.shields.io/badge/macOS-15%20o%20posterior-111111)
![SwiftUI + AppKit](https://img.shields.io/badge/SwiftUI-AppKit-f05138)
[![Licencia MIT](https://img.shields.io/badge/licencia-MIT-2ea44f)](LICENSE)

[**Descargar**](https://github.com/SebastianEPH/Explorer-macOS/releases/latest) · [Qué hace](#qué-hace) · [Instalar](#instalar) · [Atajos](#atajos) · [Para desarrolladores](#para-desarrolladores)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/img/iconos-oscuro.png">
  <img src="docs/img/iconos-claro.png" alt="Una carpeta de fotos en la vista de iconos, con tres pestañas abiertas">
</picture>

</div>

Pestañas, panel dividido, cortar y pegar de verdad, carpetas que recuerdan su vista y un menú contextual a tu gusto. Es una app nativa, gratuita y de código abierto, en español e inglés. **Todo lo que añade se puede configurar o apagar**, y cada opción enseña una vista previa antes de que la cambies.

## Qué hace

### Todo a mano en «Este Mac»

Favoritos, discos con su espacio libre y su formato, red, AirDrop, nubes y Papelera. Cada pestaña o ventana nueva empieza aquí, o en la carpeta que prefieras.

![Página Este Mac con favoritos y discos](docs/img/este-mac.png)

### Dos carpetas, una ventana

Panel dividido para comparar y arrastrar de un lado al otro. Las pestañas se arrastran fuera para hacer ventanas nuevas, y volver a una es instantáneo porque su contenido sigue en memoria. En proyectos con Git, cada archivo muestra su estado.

![Panel dividido: un proyecto con Git a la izquierda y fotos a la derecha](docs/img/panel-dividido.png)

### Listas que dicen lo que necesitas

Tamaño de las carpetas calculado solo, extensión en su propia columna, ruta en botones y una barra de estado con el espacio libre. Selecciona con un recuadro, escribe una letra para saltar a un archivo u ordena por cualquier columna.

![Vista de lista en modo oscuro](docs/img/lista.png)

### Se comporta como el Explorador de Windows 11

Intro abre, F2 renombra sin tocar la extensión, F5 actualiza y Supr manda a la Papelera. Al reemplazar una carpeta, se juntan. Cada carpeta recuerda su vista, su orden y su tamaño de iconos. ¿Prefieres el estilo del Mac? Cada comportamiento se apaga por separado.

![Ajustes: vistas de carpeta como Windows](docs/img/ajustes-windows.png)

### Tu clic derecho, a tu manera

Un menú distinto para carpetas, archivos, imágenes, comprimidos y espacio vacío. Quita lo que no usas, cambia el orden y mira el resultado al momento.

![Ajustes: menú contextual con vista previa](docs/img/ajustes-menu.png)

### Y también

| | |
|---|---|
| **Archivos** | Mover y copiar con velocidad, pausa y cancelar. Deshacer. Renombrar varios a la vez. |
| **Comprimidos** | Abre zip, rar, 7z, iso, tar y más, sin instalar nada. |
| **Fotos y vídeos** | Miniaturas, fotograma de cada vídeo, girar, cambiar tamaño y convertir. |
| **Red** | Conéctate por SMB o FTP y comparte carpetas de tu Mac. |
| **Nube** | Estado de iCloud, OneDrive, Google Drive y Dropbox; descargar o liberar espacio. |
| **Discos** | Expulsar diciendo qué app lo impide, y saber por qué un disco NTFS no deja escribir. |
| **Búsqueda** | Con filtros escritos: `tipo:imagen`, `tamaño:>10MB`, `fecha:hoy`. |
| **Rendimiento** | Carpetas de más de 200 000 archivos en menos de un segundo[^1]. |

[^1]: 205 605 archivos: de 12,3 s a 0,8 s, medido en el Mac del autor del fork.

### Con el icono que quieras

21 diseños, cada uno en claro y oscuro, con o sin fondo.

![Ajustes: los 21 iconos de la app](docs/img/ajustes-iconos.png)

## Instalar

1. Descarga `Explorer.zip` de la [última versión](https://github.com/SebastianEPH/Explorer-macOS/releases/latest) y descomprímelo.
2. Mueve **Explorer** a la carpeta **Aplicaciones**.
3. La app no está verificada por Apple, así que la primera vez macOS la bloquea. Ábrela una vez y luego ve a **Ajustes del Sistema → Privacidad y seguridad → Abrir igualmente**.
4. En **Explorer → Ajustes → Sistema → Permisos**, concede **Acceso total al disco** para que macOS no pregunte por cada carpeta.

Necesita macOS 15 o posterior. Las actualizaciones se instalan desde **Ayuda → Buscar actualizaciones…** y conservan tu configuración.

## Atajos

| Atajo | Qué hace | Atajo | Qué hace |
|---|---|---|---|
| `↩` | Abrir | `F2` | Renombrar |
| `⌘↩` | Abrir en una pestaña nueva | `⌥↩` | Información |
| `⌘X` `⌘C` `⌘V` | Cortar, copiar, pegar | `⌘Z` | Deshacer |
| `⌘T` `⌘W` | Abrir, cerrar pestaña | `⌘⇧T` | Reabrir la pestaña cerrada |
| `⌘N` | Ventana nueva | `⌘⌥S` | Panel dividido |
| `⌘1` `⌘2` `⌘3` | Lista, compacta, iconos | `⌘` + rueda | Tamaño de los iconos |
| `⌥←` `⌥→` `⌥↑` | Atrás, adelante, subir | `Espacio` | Vista rápida |
| `F4` o `⌘L` | Escribir la ruta | `F3` o `⌘F` | Buscar |
| `⌘⇧.` | Mostrar los ocultos | `F5` | Actualizar |
| `⌘⇧N` | Carpeta nueva | `⌘⇧P` | Paleta de comandos |

`↩`, `F2` y los demás atajos de Windows se apagan en **Ajustes → Archivos → Como Windows 11**; entonces `↩` renombra, como en el Finder.

## Para desarrolladores

```sh
swift run Explorer               # probar sin instalar, con ajustes aparte
Scripts/test.sh                  # todas las pruebas, en poco más de un minuto
Scripts/test.sh Undo FTP         # solo las que contengan esos nombres
sh Scripts/install_local.sh      # compilar, firmar e instalar en Aplicaciones
```

Hace falta Xcode 16 o posterior y, para instalar, la gema `xcodeproj` (`gem install xcodeproj`). El proyecto de Xcode se genera solo; no hay que editarlo.

```text
Sources/NuFinder/
├── Models/ Services/ Views/   código de Freeloader, el proyecto original
└── Fork/                      lo que añade Explorer, por tema
    ├── Archivos/      mover, copiar, deshacer, Papelera, comprimidos
    ├── ComoWindows/   teclado, nombres, vistas por carpeta, filtros
    ├── Lista/         selección, renombrar, columnas
    ├── Barras/        barra de arriba, lateral y de estado
    ├── Ventanas/      pestañas, panel dividido, menús
    ├── Paginas/       Este Mac, AirDrop, elegir carpeta
    ├── Red/           SMB y FTP
    ├── Discos/        expulsar, información, espacio
    ├── Iconos/        iconos, miniaturas, memoria
    ├── Ajustes/       pantallas de Ajustes y vistas previas
    └── Sistema/       permisos, actualizaciones
```

Las decisiones de diseño y sus porqués están en [`CLAUDE.md`](CLAUDE.md).

## Créditos

Explorer es un fork de [**Freeloader**](https://github.com/KopitarFan/Freeloader), de KopitarFan, y sigue incorporando sus novedades. Su presentación original está en [`docs/README-original.md`](docs/README-original.md).

Licencia [MIT](LICENSE).
