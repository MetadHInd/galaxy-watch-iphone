# Usar un Samsung Galaxy Watch con iPhone

**WearBridge**: apps para Wear OS e iOS con notificaciones, llamadas, música, mapas y Apple Health.

[English](README.md) · **Español**

<img src="docs/media/hero.svg" alt="Un iPhone y un reloj redondo intercambian datos por Bluetooth. Un mensaje, una llamada, una ruta y el pulso aparecen por turnos en los dos." width="100%">

Samsung no da soporte al Galaxy Watch 4 y posteriores con iPhone. WearBridge son **dos apps que se hablan por Bluetooth**, una en el reloj y otra en el iPhone, para recuperar lo que se pierde: notificaciones, llamadas, música, rutas con mapa en vivo, clima, contactos, calendario, y tus pasos, pulso y sueño en Apple Health.

- **El reloj no se modifica.** Sin root y sin cambiar el firmware.
- **La app del reloj no tiene permiso de internet.** El iPhone busca los mapas y el clima y los manda por un enlace cifrado.
- **Sin cuenta, sin servidor y sin suscripción.** La compilas y la instalas tú.

Desarrollado con un Galaxy Watch 4 (One UI Watch 6) y un iPhone 11.

## Qué hace

<table>
  <tr>
    <td align="center" valign="top" width="33%"><img src="docs/media/messages.svg" alt="Mensajes que llegan uno tras otro" width="180"><br><b>Mensajes</b><br><sub>Un aviso por chat, con la conversación completa. Respondes dictando, escribiendo o con audio, y tocas Enviar en el iPhone.</sub></td>
    <td align="center" valign="top" width="33%"><img src="docs/media/calls.svg" alt="Una llamada sonando" width="180"><br><b>Llamadas</b><br><sub>Contestas y hablas por el reloj. El canal de audio se abre solo durante la llamada, para cuidar la batería.</sub></td>
    <td align="center" valign="top" width="33%"><img src="docs/media/routes.svg" alt="Una flecha siguiendo una ruta" width="180"><br><b>Rutas</b><br><sub>Calles, giros y flecha en vivo. Una vibración es derecha, dos son izquierda. Con zoom, satélite y modo para guantes.</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/media/health.svg" alt="Un corazón latiendo y una línea de pulso" width="180"><br><b>Salud</b><br><sub>Pasos, pulso, pisos, distancia y horas de sueño van a Apple Health. El iPhone confirma cada registro que guarda.</sub></td>
    <td align="center" valign="top"><img src="docs/media/weather.svg" alt="Sol, nube y lluvia" width="180"><br><b>Clima y día</b><br><sub>Pronóstico de 24 horas y 10 días, aire, sol y luna, presión con el barómetro del reloj y tus próximos eventos.</sub></td>
    <td align="center" valign="top"><img src="docs/media/find.svg" alt="Un teléfono sonando para encontrarlo" width="180"><br><b>Buscar el iPhone</b><br><sub>Suena hasta 3 minutos, también en silencio. Se para desde cualquiera de los dos.</sub></td>
  </tr>
</table>

Qué se ha probado en aparatos reales y qué solo ha pasado sus pruebas está en [What has been tried](README.md#what-has-been-tried).

## Instalar

Necesitas un reloj con Wear OS 4 o posterior ya configurado, un iPhone con iOS 26 o posterior, y una Mac con Xcode, JDK 17, Python 3 y el Android SDK.

```bash
git clone https://github.com/MetadHInd/galaxy-watch-iphone.git
cd galaxy-watch-iphone
cp ios-app/Config/Local.xcconfig.example ios-app/Config/Local.xcconfig   # tu equipo y tu bundle ID
bash scripts/instalar-iphone.sh      # iPhone por cable y desbloqueado
adb pair IP:PUERTO_DE_EMPAREJAR      # reloj con la depuración inalámbrica activa
adb connect IP:PUERTO
bash scripts/instalar-reloj.sh
```

El guion del reloj permite dos funciones ocultas de Android para las llamadas y un permiso amplio de ajustes. Qué hacen y cómo deshacerlos está en [Calls on the watch](README.md#calls-on-the-watch).

## Límites

- iOS no deja que una app envíe mensajes por ti: la respuesta termina con tu toque en el iPhone.
- Las notificaciones solo traen texto. Las fotos y los audios llegan al reloj si los compartes con WearBridge.
- Las llamadas de WhatsApp se quedan en el iPhone.
- El sueño llega sin fases. No hay electrocardiograma, presión arterial ni pagos.
- No es un dispositivo médico.

## Créditos y licencia

Basado en [WearBridge](https://github.com/k97/WearBridge), de Karthik Rajendran y sus colaboradores, a través del [fork de jjspscl](https://github.com/jjspscl/WearBridge). Sin relación con Samsung, Apple ni Google. Licencia [MIT](LICENSE).
