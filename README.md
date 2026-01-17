Markdown

## Instrucciones de Uso

El programa se ejecuta desde la terminal. Requiere especificar un modo de procesamiento, un tiempo de espera (timeout) opcional y las rutas de los archivos o carpetas a procesar.

### Sintaxis General
```bash
./file_processor [mode] [timeout_ms] <ruta1> <ruta2> ... <rutaN>

Modos de Ejecución

    parallel (Predeterminado): Procesa los archivos simultáneamente utilizando múltiples procesos (Tasks).

    sequential: Procesa los archivos uno tras otro en un solo flujo de ejecución.

Valores Automáticos (Smart Defaults)

El sistema está diseñado para asignar valores automáticamente si el usuario los omite:

    Si no indicas el Modo: Se ejecutará en modo parallel.

    Si no indicas el Timeout: Se asignará un tiempo límite de 5000 ms (5 segundos).

Ejemplos de Ejecución
1. Especificando todos los parámetros

Procesar una carpeta en paralelo con un tiempo límite de 3 segundos (3000ms) por archivo:
Bash

./file_processor parallel 3000 ./data

2. Omitiendo el modo y el timeout

El programa usará automáticamente el modo paralelo y 5 segundos de espera por defecto:
Bash

./file_processor ./data

3. Procesando archivos específicos en orden

Ejecutar en modo secuencial para una lista selecta de archivos:
Bash

./file_processor sequential ventas.csv sistema.log