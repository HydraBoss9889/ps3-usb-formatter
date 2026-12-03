# PS3 USB Formatter v0.1

**By HydraBoss9889**

Programa para Windows que prepara pendrives y discos USB para que la PlayStation 3 los reconozca, incluso cuando son grandes (64 GB, 128 GB, 1 TB, etc.).

Hace automaticamente lo que suele fallar cuando se formatea desde Windows:

- Convierte el disco a **MBR** (la PS3 no lee GPT).
- Crea una **particion primaria**.
- La formatea en **FAT32** con un tamano de asignacion compatible.
- Permite elegir **cuanto espacio usar**.
- Opcionalmente crea una **segunda particion exFAT** para usar el resto en la PC.
- Crea las **carpetas recomendadas** de PS3.
- Incluye una herramienta para **dividir PKG/ISO de mas de 4 GB**.
- Muestra una **barra de progreso** con el paso actual.
- Incluye una guia y un registro de lo que hace.

> **ATENCION:** el formateo borra todos los datos y particiones del disco seleccionado. Verifique dos veces el numero de disco, el modelo, el tamano y el numero de serie. El programa bloquea discos de sistema/arranque, pero siempre confirme que eligio el pendrive correcto.

---

## Descargar

1. Descargue **`PS3_USB_Formatter.exe`** desde la seccion **Releases** del repositorio o directamente desde la raiz del proyecto.
2. Guardelo en una carpeta donde tenga permisos de escritura.
3. Ejecutelo y acepte el aviso de Administrador de Windows. El programa no necesita instalacion.

Tambien puede clonar el repositorio y compilarlo usted mismo (ver [Compilar desde el codigo](#compilar-desde-el-codigo)).

---

## Requisitos

- Windows 10 u 11 (Windows PowerShell 5.1).
- Permisos de Administrador (el programa los pide solo).
- Un pendrive o disco USB conectado directamente al PC (evite hubs para el formateo).
- No requiere instalar nada ni descargar herramientas.

## Como se usa

1. Conecte el pendrive o disco USB.
2. Abra **`PS3_USB_Formatter.exe`** o el acceso directo **PS3 USB Formatter** del escritorio.
3. Acepte el aviso de Administrador de Windows.
4. En **1. Seleccionar**, elija el disco correcto. Revise modelo, tamano, estilo actual y numero de serie.
5. En **2. Opciones**:
   - **Usar todo el espacio**: una sola particion FAT32 con todo el disco.
   - **Usar solo una parte**: escriba cuantos GB quiere para la PS3. El resto queda sin usar, salvo que active la segunda particion.
   - **Etiqueta**: nombre corto del volumen (solo letras, numeros, `-` y `_`; maximo 11 caracteres).
   - **Tamano de asignacion**:
     - **Automatico**: usa 32 KB cuando es posible y 64 KB en particiones grandes.
     - **32 KB**: maxima compatibilidad con PS3. Recomendado para 64 GB, 128 GB, etc.
     - **64 KB**: necesario para particiones muy grandes; la PS3 suele aceptarlo, pero algunos homebrew prefieren 32 KB.
   - **Crear carpetas recomendadas**: crea `PS3`, `PS3\UPDATE`, `PS3\SAVEDATA`, `PS3ISO`, `GAMES`, `PKG`, `packages`, `exdata`, `music`, `video` y `photo`.
   - **Crear LEEME_PS3.txt**: deja una guia dentro del USB.
   - **Segunda particion exFAT**: usa el espacio restante para archivos de PC. La PS3 solo lee la primera particion; algunos modelos pueden confundirse con dos particiones. Si eso pasa, vuelva a formatear sin esta opcion.
6. Marque la casilla de confirmacion.
7. Presione **Formatear para PS3**.
8. Lea la confirmacion final y acepte.

Al terminar, el programa muestra la letra de unidad, el sistema de archivos y el resultado. Si algo falla, el registro inferior indica el motivo.

El programa tambien verifica el resultado: confirma que el disco quedo en **MBR**, que la primera particion quedo en **FAT32**, muestra el tamano de asignacion real y escribe un archivo temporal pequeno para comprobar que la unidad se puede leer y escribir. Ese archivo se borra automaticamente.

Durante el proceso se muestra una **barra de progreso** y un texto con el paso actual: desmontar, limpiar y convertir a MBR, crear la particion, formatear en FAT32, verificar, crear carpetas y terminar.

### Discos GPT (y discos con varias particiones)

Si el pendrive esta en **GPT**, el programa lo detecta y lo convierte automaticamente a **MBR** antes de crear la particion. El proceso borra todas las particiones y la tabla GPT antigua, y deja una tabla MBR nueva con una sola particion primaria FAT32. No hace falta usar Administracion de discos ni DiskPart manualmente.

Lo mismo ocurre si el disco tiene particiones ocultas, protected, de recuperacion o de otro sistema: se limpian todas y se reconstruye desde cero. En la ventana de confirmacion se muestra el estilo actual (por ejemplo `GPT -> MBR`) antes de continuar.

### Analizar disco

El boton **Analizar disco** revisa el disco seleccionado sin modificar nada. Indica si ya esta en MBR, si la primera particion es FAT32, cuantas particiones hay, el tamano de asignacion y otros posibles problemas. Tambien cuenta los PKG que hay en la raiz del USB y avisa si no hay ninguno (el menu oficial de la PS3 no muestra PKG dentro de carpetas). Es util para saber por que la PS3 no reconoce un pendrive o un PKG que ya estaba copiado.

## Ejecutable y acceso directo

- **`PS3_USB_Formatter.exe`** es el programa que debe abrir. Pide permisos de Administrador automaticamente.
- Puede crear un acceso directo en el escritorio y apuntarlo al `.exe`.
- El `.exe` usa el archivo `PS3_USB_Formatter.ps1` que esta a su lado. Si mueve solo el `.exe`, lleva una copia interna del script y sigue funcionando.
- Si Windows muestra un aviso de SmartScreen o del antivirus por ser un ejecutable sin firma digital, permita su ejecucion solo si confia en el archivo. Tambien puede usar el lanzador `.cmd` como alternativa.
- El registro se guarda junto al programa (`PS3_USB_Formatter_log.txt`) o, si esa carpeta no permite escritura, en `%LOCALAPPDATA%\PS3_USB_Formatter`.

## Que significan las opciones

### Usar todo el espacio

Crea una sola particion FAT32 que ocupa todo el disco. Es lo mas comodo para usar el pendrive solo en la PS3.

### Usar solo una parte

Crea una primera particion FAT32 del tamano elegido. El resto puede quedar:

- **Sin usar**: lo mas seguro para la PS3.
- **Como segunda particion exFAT**: util para guardar archivos grandes en la PC. La PS3 solo lee la primera particion.

La PS3 solo reconoce la **primera particion** del disco. Por eso la particion FAT32 siempre se crea primero.

### 32 KB o 64 KB

FAT32 tiene un limite de cantidad de clusters. En la practica:

- Hasta unos **128 GB** se puede usar **32 KB**.
- Por encima de eso, Windows puede necesitar **64 KB**.
- La PS3 suele funcionar con ambos, pero **32 KB es la opcion mas compatible**.
- Si elige 32 KB para una particion demasiado grande, el programa avisa y puede impedir la operacion para evitar un formateo invalido.

### Segunda particion exFAT

Es opcional. Sirve para aprovechar el espacio que no se dio a la PS3. Por ejemplo:

- 32 GB FAT32 para la PS3.
- ~27 GB exFAT para archivos de PC en un pendrive de 64 GB.

La PS3 ignora la segunda particion. Si su PS3 no reconoce el disco con dos particiones, formatee de nuevo con una sola.

## Requisitos reales de la PS3

Segun la documentacion y la experiencia de la comunidad:

- **Tabla de particiones:** MBR. GPT no funciona en el sistema oficial.
- **Sistema de archivos:** FAT32 (FAT16 tambien, pero no es practico).
- **Particion:** primaria y primera del disco.
- **Tamano maximo practico:** 2 TB por las limitaciones de MBR/FAT32.
- **Archivos individuales:** maximo 4 GB menos 1 byte. Es una limitacion de FAT32, no del programa.
- **Sectores:** la PS3 prefiere discos con sectores logicos de 512 bytes. Algunos discos de 4K pueden no ser reconocidos.
- **Puerto USB:** conecte directamente a la PS3, sin hub. Algunos pendrives USB 3.0 rapidos consumen demasiado o no son compatibles.

El programa no puede cambiar las limitaciones fisicas del pendrive ni la compatibilidad del modelo con la PS3. Si el disco tiene sectores de 4K o la PS3 no soporta ese modelo, puede que ningun formateo lo solucione.

## PKG mayores de 4 GB

FAT32 **no permite** copiar un archivo `.pkg` de mas de 4 GB. No es un problema de particiones ni de MBR: es el limite del sistema de archivos.

> **Importante:** una PS3 con firmware oficial no instala archivos `.pkg` desde un USB. Para ver la opcion **Install Package Files** o usar MultiMAN/webMAN necesita **CFW** (custom firmware) o **HEN** instalado. Este programa prepara el almacenamiento, pero no instala homebrew ni modifica la consola.

El programa incluye **Dividir PKG > 4 GB**:

1. Presione el boton.
2. Elija el archivo `.pkg` (o `.iso`) mayor de 4 GB.
3. Elija la carpeta de destino (por ejemplo, la raiz del USB FAT32).
4. Espere a que cree las partes `archivo.pkg.66600`, `.66601`, etc.
5. Copie **todas** las partes al USB.
6. En la PS3, con **MultiMAN**, copie la primera parte a `dev_hdd0/packages`; MultiMAN une las partes automaticamente.
7. Instale el PKG resultante.

Tambien puede:

- Instalar por **FTP** desde la PC al disco interno de la PS3.
- Usar una unidad **NTFS/exFAT** con `prepISO` + `webMAN MOD` o herramientas similares. El sistema oficial de la PS3 no lee NTFS/exFAT; esas herramientas agregan soporte.

### Donde poner el PKG

- **Menu oficial de la PS3 (Package Manager):** el `.pkg` debe estar en la **raiz** del USB, no dentro de una carpeta.
- **MultiMAN u otros gestores:** puede estar en la carpeta `PKG` o `packages`.
- **Actualizacion de sistema:** `PS3\UPDATE\PS3UPDAT.PUP`.

## Carpetas que crea

| Carpeta | Uso |
|---|---|
| `PS3\UPDATE` | Actualizacion `PS3UPDAT.PUP` |
| `PS3\SAVEDATA` | Copias de partidas |
| `PS3\THEME` | Temas |
| `PS3\EXPORT` | Datos exportados |
| `PS3ISO` | Juegos ISO (webMAN/MultiMAN) |
| `GAMES` | Juegos en formato carpeta |
| `PKG` | Paquetes para MultiMAN |
| `packages` | Carpeta alternativa para gestores |
| `exdata` | Archivos `.rap` |
| `music`, `video`, `photo` | Multimedia |

## Solucion de problemas

### No aparece ningun disco USB

- Conecte el pendrive directamente, sin hub.
- Pruebe otro puerto USB.
- Presione **Actualizar**.
- Verifique en Administracion de discos que Windows vea el disco.
- Algunos discos USB externos con adaptador pueden reportarse como otro tipo de bus; el programa intenta detectarlos por `USBSTOR`.

### El formateo falla

- Cierre Explorador de Windows y cualquier programa que use el pendrive.
- Desactive temporalmente el antivirus si bloquea DiskPart.
- Verifique que el pendrive no tenga proteccion contra escritura.
- Pruebe otro cable, otro puerto y, si es posible, otro pendrive.
- Si el disco es de marca desconocida, compruebe su capacidad real con `h2testw`. Las unidades falsas fallan al formatear o pierden datos.

### La PS3 sigue sin reconocerlo

1. Confirme que el disco quedo en **MBR** y **FAT32** (el programa lo muestra en el registro).
2. Pruebe el puerto USB 2.0 de la PS3 (no un hub).
3. Pruebe con una sola particion (desactive la segunda).
4. Pruebe 32 KB de asignacion y una particion de 64 GB o menos.
5. Pruebe otro pendrive. Algunos modelos simplemente no son compatibles.
6. Si el disco reporta sectores logicos de 4K, pruebe uno de 512 bytes.

### El PKG no aparece en la PS3

- Para el menu oficial, el `.pkg` debe estar en la **raiz** del USB.
- Verifique que el archivo no supere 4 GB. Si supera, dividalo y una las partes con MultiMAN.
- Pruebe con MultiMAN o webMAN, que permiten explorar carpetas.
- Si el PKG esta corrupto o es de otra region, la PS3 puede rechazarlo.

### Error de politica de ejecucion

Use el lanzador `Iniciar_PS3_USB_Formatter.cmd`; ya incluye `-ExecutionPolicy Bypass`. Si descargo los archivos de Internet, Windows puede bloquearlos: clic derecho > Propiedades > Desbloquear.

## Diagnostico

Para probar la instalacion sin formatear nada:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\PS3_USB_Formatter.ps1 -SelfTest
```

Para probar la interfaz y la logica de validacion con un disco simulado:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\PS3_USB_Formatter.ps1 -UiTest
```

## Archivos del proyecto

- `PS3_USB_Formatter.exe`: programa ejecutable (interfaz + DiskPart). Es el que se abre normalmente.
- `PS3_USB_Formatter.ps1`: codigo fuente principal. El `.exe` lo usa si esta junto a el.
- `Iniciar_PS3_USB_Formatter.cmd`: lanzador alternativo con PowerShell, por si el `.exe` no arranca.
- `build.ps1`: compila el `.exe` a partir del script y del launcher.
- `tests\Test-Project.ps1`: pruebas de sintaxis, BOM, self-test e interfaz.
- `src\launcher\Program.cs`: codigo del lanzador C# que incrusta el script en el `.exe`.
- `src\launcher\app.ico`: icono del programa.
- `.github\workflows\tests.yml`: integracion continua (pruebas y compilacion en GitHub Actions).
- `README.md`: este documento.
- `LICENSE`: licencia MIT.
- `PS3_USB_Formatter_log.txt`: registro que se crea automaticamente junto al programa con lo que ocurrio en cada ejecucion. Util para diagnosticar fallos (no se sube al repositorio).

## Compilar desde el codigo

Requisitos: Windows 10/11 y .NET Framework 4.x (incluido en Windows).

```powershell
git clone <URL-del-repositorio>
cd "Proyecto predeterminado"
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Test
```

El comando genera `PS3_USB_Formatter.exe`, verifica que el script embebido coincida con el fuente y ejecuta las pruebas. Sin `-Test` solo compila.

Para ejecutar solo las pruebas:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Project.ps1 -IncludeUi
```

## Notas tecnicas

- Usa `diskpart` incluido en Windows para limpiar el disco, convertir a MBR, crear la particion y formatear.
- Si `diskpart` falla al formatear, intenta un formateo alternativo con `format.com`.
- La segunda particion se formatea en exFAT con 32 KB de asignacion.
- El programa no descarga nada ni envia datos a Internet.
- El codigo es un script de PowerShell legible y modificable.

## Version 0.1

- Primera version publica.
- Interfaz en espanol con **barra de progreso** y texto del paso actual.
- Conversion automatica **GPT -> MBR**, limpieza total del disco y creacion de una particion primaria FAT32.
- Verificacion final de FAT32, tamano de asignacion real y prueba de escritura/lectura.
- Divisor de PKG/ISO mayores de 4 GB con su propia barra de progreso.
- Registro de diagnostico y boton **Analizar disco**.

## Licencia

Distribuido bajo la licencia **MIT**. Consulte el archivo [LICENSE](LICENSE).

## Aviso

Este programa esta pensado para preparar almacenamiento externo para una PS3. Uselo solo con discos y contenido que tenga derecho a usar. El autor no se hace responsable por perdida de datos por seleccionar el disco equivocado o por fallas del hardware.

---

Hecho por **HydraBoss9889**.
