# Bajadito

**Descargador de videos gratuito para Mac**, hecha en Chile por [Punto Papaya](https://www.puntopapaya.com).

- Baja videos y listas desde los sitios compatibles con yt-dlp, hasta tres a la vez.
- Guarda en **MP4**, **ProRes 422** para editar, **MP3** o **WAV**.
- Trae subtítulos en español e inglés cuando existen.
- No baja videos con DRM.

## Descargar

**[Descargar Bajadito.dmg](../../releases/latest/download/Bajadito.dmg)**

Para macOS 13 o posterior, con chip Apple o Intel. Descarga solo material propio o que tengas permiso de usar.

### Componentes de terceros

La app los baja la primera vez; no vienen incluidos y cada uno conserva su licencia:
[yt-dlp](https://github.com/yt-dlp/yt-dlp), [Deno](https://github.com/denoland/deno) y FFmpeg, compilado por [ffmpeg-static](https://github.com/eugeneware/ffmpeg-static).

## Abrirla la primera vez

1. Arrastra Bajadito a **Aplicaciones** y ábrela. En el aviso, aprieta **Listo**.
2. Ve a **Configuración del Sistema › Privacidad y seguridad**, baja hasta **Seguridad** y aprieta **Abrir igualmente**.

## Colaborar

Es gratis. Si te sirvió, puedes apoyar a Punto Papaya en **[link.mercadopago.cl/puntopapaya](https://link.mercadopago.cl/puntopapaya)**.

## Construirla desde el código

Necesitas las Command Line Tools de Apple (`xcode-select --install`).

```bash
bash crear_dmg.command   # crea dist/Bajadito.dmg
```

Se entrega tal cual, sin garantías.
