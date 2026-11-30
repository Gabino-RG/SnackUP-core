"""Generate Sprint 10 HTML/PDF from the same JSON source.

Requires reportlab. Run from any directory:
    python tools/generate_sprint10_docs.py
Keep release facts in docs/sprint10.json; missing facts stay visibly pending.
Historical APK evidence is intentionally preserved in docs/evidencias/.
"""

from __future__ import annotations

import argparse
import html
import json
import math
import shutil
from pathlib import Path

from reportlab.graphics.shapes import Drawing, Line, Polygon, Rect, String
from reportlab.lib import colors
from reportlab.lib.enums import TA_LEFT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import (
    Image, KeepTogether, PageBreak, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle,
)


INK = '#233547'
ORANGE = '#D75F19'
PALE = '#F4F6F8'
LINE = '#D8DFE4'


def esc(value):
    return html.escape(str(value), quote=True)


def fact(value):
    return str(value) if value is not None and value != '' else 'Pendiente de registrar'


def release_rows(data):
    release = data['release']
    rows = [
        ['Versión preparada', release['version']],
        ['Estado de liberación', release['status']],
        ['Commit del código', fact(release.get('commit'))],
        ['Archivo APK', fact(release.get('apk_filename'))],
        ['Tamaño APK (bytes)', fact(release.get('apk_bytes'))],
        ['SHA256 APK', fact(release.get('apk_sha256'))],
        ['Firma', fact(release.get('signature'))],
        ['Ejecución CI', fact(release.get('ci_url'))],
        ['Pruebas del corte', fact(release.get('automated_tests'))],
        ['Dispositivo / recorrido', fact(release.get('device_validation'))],
        ['Reglas y despliegue', fact(release.get('deployment_status'))],
    ]
    if data.get('next_release'):
        rows.append(['Próximo corte, aún no acreditado', data['next_release']['version']+' - '+data['next_release']['status']])
    if data.get('source_branch'):
        rows.append(['Fuentes exactas del APK entregado', data['source_branch']['verified_source_url']])
        rows.append(['Avance posterior de la rama', data['source_branch']['version']+' / '+data['source_branch']['commit']+' - CI aprobada; sin atribución de pruebas físicas14.'])
    return rows


def baseline_rows(data):
    base = data['baseline']
    return [[key, base[field]] for key, field in [
        ('Versión histórica', 'version'), ('Commit histórico', 'commit'),
        ('SHA256 APK histórico', 'apk_sha256'), ('Dispositivo', 'device'),
        ('Instalación', 'install_date'), ('Pruebas históricas', 'tests'),
    ]]


def edges(figure):
    nodes = {node['id']: node for node in figure['nodes']}
    for source, target in figure['edges']:
        a, b = nodes[source], nodes[target]
        if a['y'] == b['y']:
            yield a['x'] + a['w'], a['y'] + a['h'] / 2, b['x'], b['y'] + b['h'] / 2
        else:
            yield a['x'] + a['w'] / 2, a['y'] + a['h'], b['x'] + b['w'] / 2, b['y']


def figure_svg(figure):
    width, height = figure['width'], figure['height']
    parts = [f'<svg viewBox="0 0 {width} {height}" role="img" aria-label="Arquitectura de SnackUP">',
             '<defs><marker id="arrow" markerWidth="8" markerHeight="8" refX="7" refY="4" orient="auto"><path d="M0,0 L8,4 L0,8" fill="#D75F19"/></marker></defs>']
    for x1, y1, x2, y2 in edges(figure):
        parts.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{ORANGE}" stroke-width="1.5" marker-end="url(#arrow)"/>')
    for node in figure['nodes']:
        parts.append(f'<rect x="{node["x"]}" y="{node["y"]}" width="{node["w"]}" height="{node["h"]}" rx="7" fill="{PALE}" stroke="{LINE}"/>')
        start = node['y'] + node['h'] / 2 - (len(node['lines']) - 1) * 7
        for index, line in enumerate(node['lines']):
            weight = 'bold' if index == 0 else 'normal'
            parts.append(f'<text x="{node["x"] + node["w"] / 2}" y="{start + index * 14}" text-anchor="middle" dominant-baseline="middle" font-family="Arial,sans-serif" font-size="11" font-weight="{weight}" fill="{INK}">{esc(line)}</text>')
    parts.append('</svg>')
    return ''.join(parts)


def html_table(headers, rows, weights=None):
    head = ''.join(f'<th>{esc(cell)}</th>' for cell in headers)
    body = ''.join('<tr>' + ''.join(f'<td>{esc(cell)}</td>' for cell in row) + '</tr>' for row in rows)
    columns = '<colgroup>' + ''.join(f'<col style="width:{weight*100}%">' for weight in weights) + '</colgroup>' if weights else ''
    return f'<table>{columns}<thead><tr>{head}</tr></thead><tbody>{body}</tbody></table>'


def generate_html(data, annexes, destination):
    parts = ['<!doctype html><html lang="es"><meta charset="utf-8">',
             f'<title>{esc(data["title"])} - Sprint 10</title>',
             '''<style>body{font:10.5pt/1.45 Arial,sans-serif;color:#233547;max-width:900px;margin:40px auto;padding:0 20px}h1{font-size:34pt;margin-bottom:0}h2{font-size:17pt;margin-top:30px;break-after:avoid}h3{font-size:12pt}.eyebrow{color:#D75F19;font-weight:bold;letter-spacing:1px}.cover{border-top:8px solid #D75F19;padding-top:24px}table{border-collapse:collapse;width:100%;margin:14px 0;font-size:9pt;table-layout:fixed}td,th{border:1px solid #D8DFE4;padding:8px;vertical-align:top;overflow-wrap:anywhere;text-align:left}th{background:#233547;color:white}tr:nth-child(even){background:#F4F6F8}tr{break-inside:avoid}thead{display:table-header-group}figure{margin:18px 0;break-inside:avoid}figure svg{width:100%;height:auto}figcaption,.note{font-size:9pt;color:#556574}li{margin:7px 0}.release{border-left:4px solid #D75F19;padding:12px;background:#FFF5EC}a{color:#B84C0E;overflow-wrap:anywhere}@media print{@page{size:A4;margin:16mm}body{margin:0;padding:0;max-width:none;font-size:10pt}.cover{break-after:page}section{break-before:auto}a{color:inherit;text-decoration:none}}</style>''',
             '<body><header class="cover">',
             f'<p class="eyebrow">{esc(data["institution"])}</p><h1>{esc(data["title"])}</h1><h2>{esc(data["subtitle"])}</h2>',
             f'<p>{esc(data["course"])}<br>{esc(data["course_identifier"])}<br>{esc(data["date"])}</p>',
             html_table(['Integrante', 'Papel en el equipo'], data['team']),
             f'<p class="note">{esc(data["team_source"])}</p><p>{esc(data["evaluation"])}</p>',
             f'<p class="release">Versión {esc(data["release"]["version"])}: {esc(data["release"]["status"])}</p></header>',
             '<section><h2>Registro de liberación</h2>', html_table(['Dato', 'Registro'], release_rows(data)),
             '<h3>Evidencia de referencia del APK anterior</h3>', html_table(['Dato', 'Registro histórico'], baseline_rows(data)), '</section>']
    for section in data['sections']:
        parts.append(f'<section><h2>{esc(section["title"])}</h2>')
        parts.extend(f'<p>{esc(text)}</p>' for text in section.get('paragraphs', []))
        if section.get('figure'):
            figure = section['figure']
            parts.append('<figure>' + figure_svg(figure) + '<figcaption>' + esc(figure['caption']) + '</figcaption></figure>')
        if section.get('screenshots'):
            parts.append('<div style="display:flex;gap:12px;break-inside:avoid">')
            for screenshot in section['screenshots']:
                parts.append('<figure style="flex:1;min-width:0"><img style="width:100%;height:auto" src="'+esc(screenshot['path'])+'" alt="'+esc(screenshot['caption'])+'"><figcaption>'+esc(screenshot['caption'])+'</figcaption></figure>')
            parts.append('</div>')
        if section.get('table'):
            table = section['table']
            parts.append(html_table(table['headers'], table['rows'], table.get('weights')))
        if section.get('bullets'):
            parts.append('<ul>' + ''.join(f'<li>{esc(text)}</li>' for text in section['bullets']) + '</ul>')
        parts.append('</section>')
    rows = [[item['sprint'], item['file'], item['pages'], item['classification']] for item in annexes['files']]
    parts.extend(['<section><h2>Índice de antecedentes originales</h2>', f'<p>{esc(annexes["scope"])}</p>',
                  html_table(['Sprint', 'Archivo del paquete', 'Páginas', 'Estado documental'], rows),
                  '<p class="note">Fuente, fecha, tamaño y SHA256 completos en ANEXOS_SPRINTS_1_9.json. Las copias PDF se conservan en antecedentes/.</p></section></body></html>'])
    destination.write_text('\n'.join(parts), encoding='utf-8', newline='\n')


def pdf_fonts():
    regular, bold = Path('C:/Windows/Fonts/arial.ttf'), Path('C:/Windows/Fonts/arialbd.ttf')
    if regular.exists() and bold.exists():
        pdfmetrics.registerFont(TTFont('SnackBody', str(regular)))
        pdfmetrics.registerFont(TTFont('SnackBold', str(bold)))
        return 'SnackBody', 'SnackBold'
    return 'Helvetica', 'Helvetica-Bold'


def pdf_figure(figure, body_font, bold_font, width):
    scale = width / figure['width']
    height = figure['height']
    drawing = Drawing(figure['width'], height)
    for x1, y1, x2, y2 in edges(figure):
        y1, y2 = height - y1, height - y2
        drawing.add(Line(x1, y1, x2, y2, strokeColor=colors.HexColor(ORANGE), strokeWidth=1.4))
        angle = math.atan2(y2-y1, x2-x1)
        tip = [x2, y2, x2-7*math.cos(angle-0.45), y2-7*math.sin(angle-0.45), x2-7*math.cos(angle+0.45), y2-7*math.sin(angle+0.45)]
        drawing.add(Polygon(tip, fillColor=colors.HexColor(ORANGE), strokeColor=None))
    for node in figure['nodes']:
        y = height-node['y']-node['h']
        drawing.add(Rect(node['x'], y, node['w'], node['h'], rx=6, ry=6,
                         fillColor=colors.HexColor(PALE), strokeColor=colors.HexColor(LINE)))
        top = y+node['h']/2+(len(node['lines'])-1)*7-3
        for index, text in enumerate(node['lines']):
            drawing.add(String(node['x']+node['w']/2, top-index*14, text, textAnchor='middle',
                               fontName=bold_font if index == 0 else body_font, fontSize=10.2,
                               fillColor=colors.HexColor(INK)))
    drawing.scale(scale, scale)
    drawing.width, drawing.height = width, height*scale
    return drawing


def generate_pdf(data, annexes, destination, asset_root):
    body_font, bold_font = pdf_fonts()
    styles = getSampleStyleSheet()
    styles.add(ParagraphStyle(name='BodyS', fontName=body_font, fontSize=9.6, leading=13.5, textColor=colors.HexColor(INK), spaceAfter=7))
    styles.add(ParagraphStyle(name='SmallS', parent=styles['BodyS'], fontSize=8.1, leading=10.5, textColor=colors.HexColor('#556574')))
    styles.add(ParagraphStyle(name='CellS', parent=styles['BodyS'], fontSize=8.0, leading=10.5, spaceAfter=0, splitLongWords=True))
    styles.add(ParagraphStyle(name='HeaderS', parent=styles['CellS'], fontName=bold_font, textColor=colors.white))
    styles.add(ParagraphStyle(name='TitleS', fontName=bold_font, fontSize=33, leading=38, textColor=colors.HexColor(INK), spaceAfter=12))
    styles.add(ParagraphStyle(name='SubS', fontName=bold_font, fontSize=17, leading=22, textColor=colors.HexColor(ORANGE), spaceAfter=16))
    styles.add(ParagraphStyle(name='H2S', fontName=bold_font, fontSize=14, leading=18, textColor=colors.HexColor(INK), spaceBefore=15, spaceAfter=9, keepWithNext=True))
    styles.add(ParagraphStyle(name='H3S', parent=styles['H2S'], fontSize=11, leading=14))
    page_width, page_height = A4
    margin = 16*mm
    width = page_width-2*margin
    doc = SimpleDocTemplate(str(destination), pagesize=A4, rightMargin=margin, leftMargin=margin,
                            topMargin=19*mm, bottomMargin=18*mm, title='SnackUP - Sprint 10',
                            author='Equipo SPC / SnackUP')
    def paragraph(text, style='BodyS'):
        return Paragraph(esc(text), styles[style])
    def table(headers, rows, weights=None):
        weights = weights or ([0.28, 0.72] if len(headers)==2 else [1/len(headers)]*len(headers))
        values = [[paragraph(cell, 'HeaderS') for cell in headers]]
        values.extend([paragraph(cell, 'CellS') for cell in row] for row in rows)
        result = Table(values, colWidths=[width*w for w in weights], repeatRows=1, hAlign='LEFT')
        result.setStyle(TableStyle([('BACKGROUND',(0,0),(-1,0),colors.HexColor(INK)),
                                   ('ROWBACKGROUNDS',(0,1),(-1,-1),[colors.white,colors.HexColor(PALE)]),
                                   ('GRID',(0,0),(-1,-1),0.45,colors.HexColor(LINE)),
                                   ('VALIGN',(0,0),(-1,-1),'TOP'),('LEFTPADDING',(0,0),(-1,-1),7),
                                   ('RIGHTPADDING',(0,0),(-1,-1),7),('TOPPADDING',(0,0),(-1,-1),6),
                                   ('BOTTOMPADDING',(0,0),(-1,-1),6)]))
        return result
    def footer(canvas, current):
        canvas.saveState()
        canvas.setStrokeColor(colors.HexColor(ORANGE)); canvas.setLineWidth(2)
        canvas.line(margin,page_height-12*mm,page_width-margin,page_height-12*mm)
        canvas.setFillColor(colors.HexColor('#667584')); canvas.setFont(body_font,7.5)
        canvas.drawString(margin,10*mm,'SnackUP | Sprint 10 | '+data['date'])
        canvas.drawRightString(page_width-margin,10*mm,'Página '+str(current.page))
        canvas.restoreState()
    story = [Spacer(1,12*mm), paragraph(data['institution'],'SmallS'), Spacer(1,8*mm),
             paragraph(data['title'],'TitleS'), paragraph(data['subtitle'],'SubS'),
             paragraph(data['course']),paragraph(data['course_identifier']),paragraph(data['date']),
             Spacer(1,9*mm),table(['Integrante','Papel en el equipo'],data['team'],[0.55,0.45]),
             Spacer(1,5*mm),paragraph(data['team_source'],'SmallS'),Spacer(1,6*mm),
             paragraph(data['evaluation']),Spacer(1,5*mm),
             paragraph('Versión '+data['release']['version']+' - '+data['release']['status'],'H3S'),PageBreak(),
             paragraph('Registro de liberación','H2S'),table(['Dato','Registro'],release_rows(data)),
             paragraph('Evidencia de referencia del APK anterior','H3S'),table(['Dato','Registro histórico'],baseline_rows(data))]
    for section in data['sections']:
        story.append(paragraph(section['title'],'H2S'))
        story.extend(paragraph(text) for text in section.get('paragraphs',[]))
        if section.get('figure'):
            figure=section['figure']
            story.append(KeepTogether([pdf_figure(figure,body_font,bold_font,width),paragraph(figure['caption'],'SmallS')]))
        if section.get('screenshots'):
            screenshots=section['screenshots'];cell_width=width/len(screenshots)
            images=[];captions=[]
            for screenshot in screenshots:
                picture=Image(str(asset_root/screenshot['path']))
                factor=min((cell_width-8)/picture.imageWidth,350/picture.imageHeight)
                picture.drawWidth=picture.imageWidth*factor;picture.drawHeight=picture.imageHeight*factor
                images.append(picture);captions.append(paragraph(screenshot['caption'],'SmallS'))
            panel=Table([images,captions],colWidths=[cell_width]*len(screenshots))
            panel.setStyle(TableStyle([('VALIGN',(0,0),(-1,-1),'TOP'),('ALIGN',(0,0),(-1,0),'CENTER'),('LEFTPADDING',(0,0),(-1,-1),4),('RIGHTPADDING',(0,0),(-1,-1),4)]))
            story.append(KeepTogether([panel,Spacer(1,8)]))
        if section.get('table'):
            tab=section['table']; weights=tab.get('weights') or ([0.25,0.35,0.40] if len(tab['headers'])==3 else None)
            story.append(table(tab['headers'],tab['rows'],weights));story.append(Spacer(1,5))
        for text in section.get('bullets',[]):story.append(paragraph('- '+text))
    story.extend([PageBreak(),paragraph('Índice de antecedentes originales','H2S'),paragraph(annexes['scope'])])
    rows=[[item['sprint'],item['file'],item['pages'],item['classification']] for item in annexes['files']]
    story.append(table(['Sprint','Archivo del paquete','Páginas','Estado documental'],rows,[0.09,0.42,0.09,0.40]))
    story.append(Spacer(1,8));story.append(paragraph('Fuente, fecha, tamaño y SHA256 completos en ANEXOS_SPRINTS_1_9.json. Las copias PDF se conservan en antecedentes/.','SmallS'))
    doc.build(story,onFirstPage=footer,onLaterPages=footer)


def generate_text_records(data, annexes, output_dir):
    release=data['release']
    lines=['SNACKUP - ENTREGA DEL SPRINT 10',data['date'],'',
           'REGISTRO ACTUAL']
    lines.extend(key+': '+value for key,value in release_rows(data))
    lines.extend(['','DOCUMENTACIÓN',
                  'SnackUP_Documentacion_Sprint10.pdf y Sprint10.html proceden de sprint10.json.',
                  'ANEXOS_SPRINTS_1_9.json identifica '+str(annexes['count'])+' PDF originales.',
                  'Las copias se incluyen en antecedentes/ fuera del código Git.',
                  'La planeación y los resultados históricos no certifican el APK actual.',
                  '', 'COMPATIBILIDAD',fact(release.get('compatibility')),
                  '', 'ENTREGA',data['evaluation'],
                  'Scrum Master sube APK y documentación; los demás marcan entregada.',
                  'Todos los integrantes asisten presencialmente y puntuales.',
                  'No incluir credenciales, archivos privados ni claves administrativas.'])
    (output_dir/'LEEME_ENTREGA.txt').write_text('\n'.join(lines)+'\n',encoding='utf-8',newline='\n')
    lines=['SNACKUP SPRINT 10 - PRUEBAS Y CIERRE',data['date'],'',
           'CORTE ACTUAL: '+release['version'],fact(release.get('automated_tests')),
           'CI: '+fact(release.get('ci_url')),
           'Android: '+fact(release.get('device_validation')),
           'Despliegue: '+fact(release.get('deployment_status')),
           '', 'EVIDENCIA HISTÓRICA SEPARADA: '+data['baseline']['version'],
           data['baseline']['tests'],data['baseline']['device'],
           'Instalación: '+data['baseline']['install_date'],
           'La revisión previa cubrió registro/login, catálogo, búsqueda, favoritos y carrito.',
           'No cubrió pedido completo entre roles, entrega QR ni CRUD de negocio.',
           '', 'CASOS A REGISTRAR SOBRE EL APK Y REGLAS FINALES',
           'M01 Instalar el APK identificado por SHA256 y comprobar versión y arranque.',
           'M02 Registro/login, error de credenciales y cierre de sesión.',
           'M03 Catálogo, búsqueda, detalle, favorito, cantidades y carrito.',
           'M04 Crear, consultar, editar y eliminar producto temporal como dueño.',
           'M05 Pedido entre estudiante y negocio con preparación, listo y entrega QR.',
           'M06 Rechazar QR ajeno; comprobar alternativa manual y permisos de cámara.',
           'M07 Rechazar recogida pasada y reordenar con datos actuales.',
           'M08 Comprobar reserva, cancelación y consumo de stock sin doble operación.',
           'M09 Clima y fallos de red/API sin bloquear menú.',
           'M10 Reglas/índices publicados y rechazo de acceso no autorizado.',
           'M11 Recuperación de contraseña y recepción del correo, si se demuestra.',
           'Registrar fecha, ejecutor, pasos, esperado, observado, resultado y evidencia.',
           '', 'LÍMITES',fact(release.get('compatibility')),
           'Avisos foreground no acreditan push con app cerrada.',
           'Tarjeta/Vale no acreditan pasarela de cobro.',
           'La cuenta beta ficticia no acredita identidad institucional.',
           'No sobrescribir ni atribuir a este APK los logs antiguos de docs/evidencias/.']
    if data.get('final_validation_summary'):
        lines.extend(['','CIERRE FUNCIONAL ACREDITADO',*data['final_validation_summary']])
    (output_dir/'PRUEBAS_Y_CIERRE.txt').write_text('\n'.join(lines)+'\n',encoding='utf-8',newline='\n')
    if data.get('next_release'):
        with (output_dir/'PRUEBAS_Y_CIERRE.txt').open('a',encoding='utf-8',newline='\n') as handle:
            handle.write('\nPRÓXIMO CORTE AÚN NO ACREDITADO: '+data['next_release']['version']+' - '+data['next_release']['status']+'\n')


def generate_readme(data, destination):
    release=data['release']
    target=data.get('next_release',release)['version']
    build_name,build_number=target.split('+',1)
    rows='\n'.join('| '+key+' | '+value.replace('|','/')+' |' for key,value in release_rows(data))
    text=f'''# SnackUP - Sprint 10

Aplicación móvil Flutter para pedidos de cafetería universitaria con estudiante y negocio, Firebase Auth/Firestore, catálogo, carrito y entrega por QR.

## Corte de entrega

| Dato | Registro |
|---|---|
{rows}

La evidencia física anterior corresponde a **{data['baseline']['version']}**, instalada en {data['baseline']['device']}. Registro/login, lectura de catálogo, búsqueda, favoritos y carrito fueron observados allí; no se atribuyen automáticamente al APK nuevo.

La entrega reproducible se fija al commit **{release['commit']}**: [fuentes exactas del APK14](https://github.com/Gabino-RG/SnackUP-core/tree/{release['commit']}). La rama posterior contiene **1.0.5+15 / 1505ffd**, con mejora preventiva de desmontaje de listeners al cerrar sesión y CI aprobada; no se le atribuye la validación física del APK14 ni se incluye su APK en esta entrega.

## Documentación y antecedentes

- [Informe Sprint 10](docs/SnackUP_Documentacion_Sprint10.pdf) y [HTML](docs/Sprint10.html).
- [Fuente única JSON](docs/sprint10.json), [pruebas y cierre](docs/PRUEBAS_Y_CIERRE.txt) y [guía de entrega](docs/LEEME_ENTREGA.txt).
- [Índice de originales de Sprints 1 a 9](docs/ANEXOS_SPRINTS_1_9.json). Las copias PDF se entregan en `antecedentes/`, fuera de Git por tamaño. Planeaciones y resultados históricos conservan su alcance.
- Regenerar con `python tools/generate_sprint10_docs.py` y ReportLab instalado. Renderizar el PDF con Poppler y verificar las páginas antes de entregar. No modificar HTML/PDF a mano.

## Entorno y comandos

CI Android: Flutter 3.32.4 / Dart 3.8.x, Java 17, Android SDK 36 y NDK 27.0.12077973. El emulador Firestore usa Node 24, Java 21 y Firebase CLI 15.37.0.

```powershell
git clone --no-checkout https://github.com/Gabino-RG/SnackUP-core.git SnackUP-verificado-14
Set-Location SnackUP-verificado-14
git checkout --detach {release['commit']}
flutter pub get
flutter analyze --no-fatal-infos
flutter test --reporter expanded
firebase emulators:exec --only firestore --project demo-snackup-sprint9 "node tools/run_firestore_tests.mjs"
flutter build apk --release --build-name={build_name} --build-number={build_number}
```

El runner de reglas rechaza un host que no sea el emulador local seleccionado. Los tests usan datos ficticios; no ejecutarlos contra la base real.

La salida Android es `build/app/outputs/flutter-apk/app-release.apk`. El workflow `.github/workflows/android-apk.yml` conserva el APK académico, firma y SHA256 como artefactos por 30 días. Debe adjuntarse el APK descargable a la asignación, además de instalar y probar ese mismo archivo. El build académico usa firma debug; no equivale a una firma propia de producción. Una actualización Android requiere firma compatible.

## Arquitectura y roles

La selección del curso es **Arquitectura modular en capas sobre Firebase BaaS**, documentada en la planeación original, páginas 36 y 39. Flutter se organiza por funcionalidades; los servicios separan clima, fotografías y transiciones de entrega. Varias pantallas aún consultan Firebase directamente: la separación por repositorios es progresiva y no se declara MVVM completo ni Provider como estado realmente utilizado.

El registro crea una cuenta de estudiante. El acceso de negocio depende del rol autorizado y de `businesses.ownerId`; elegir su pantalla no concede permisos. El equipo documentado es Francisco Arturo Munguía López (Scrum Master), Juan Carlos Jaimes Meneses (PO/QA), Sabina Pérez Olvera (frontend) y Miriam Edith García Miguel (backend). {data['course_identifier']}.

## Inventario, reglas y compatibilidad

`OrderFulfillmentService` reserva stock al pasar de pendiente a preparación; cancelar libera esa reserva y completar la consume. La transacción y las reglas deben corresponder al mismo corte. {fact(release.get('compatibility'))}

{fact(release.get('deployment_status'))} Compilar o pasar emulador no publica reglas ni índices. Preparar acceso autorizado a los servicios para la evaluación y comprobar el flujo completo de ambos roles.

La configuración cliente corresponde a Firebase `snackup-8fe96` y paquete `com.example.snackup`. No incluir credenciales administrativas, contraseñas de cuentas, keystores ni archivos privados. Google Services cliente no sustituye Auth y Rules como autorización.

## Límites de la demostración

Open-Meteo usa coordenadas fijas del campus, timeout y caché sin enviar GPS o identidad personal. Los avisos del negocio funcionan dentro de la app activa mediante Firestore y sonido; no se acredita push con la app cerrada. Los métodos de pago son una selección del pedido, sin pasarela. El cifrado administrado de Firebase no equivale a cifrado propio de campos ni extremo a extremo. Las cuentas ficticias beta autorizadas no prueban identidad institucional.

## Integración y evaluación

Prohibido hacer push directo a `main` o `develop`; los cambios se revisan mediante PR con al menos una aprobación del equipo. Los commits de documentación y este generador no crean otro APK en el workflow.

{data['evaluation']} Solo Scrum Master sube APK y documentación; los demás marcan entregada. Todos los integrantes deben asistir y demostrar la versión móvil, junto con cualquier interfaz complementaria necesaria.
'''
    if data.get('final_validation_summary'):
        text+='\n## Resultados funcionales acreditados\n\n'+'\n'.join('- '+line for line in data['final_validation_summary'])+'\n'
    destination.write_text(text,encoding='utf-8',newline='\n')


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    root=Path(__file__).resolve().parents[1]
    parser.add_argument('--source',type=Path,default=root/'docs/sprint10.json')
    parser.add_argument('--annexes',type=Path,default=root/'docs/ANEXOS_SPRINTS_1_9.json')
    parser.add_argument('--output-dir',type=Path,default=root/'docs')
    args=parser.parse_args()
    data=json.loads(args.source.read_text(encoding='utf-8'))
    annexes=json.loads(args.annexes.read_text(encoding='utf-8'))
    args.output_dir.mkdir(parents=True,exist_ok=True)
    for section in data['sections']:
        for screenshot in section.get('screenshots',[]):
            relative=Path(screenshot['path'])
            if relative.is_absolute() or '..' in relative.parts:
                raise ValueError('Screenshot paths must stay inside the documentation directory.')
            source_asset=args.source.parent/relative
            target_asset=args.output_dir/relative
            if source_asset.resolve()!=target_asset.resolve():
                target_asset.parent.mkdir(parents=True,exist_ok=True)
                shutil.copyfile(source_asset,target_asset)
    generate_html(data,annexes,args.output_dir/'Sprint10.html')
    generate_pdf(data,annexes,args.output_dir/'SnackUP_Documentacion_Sprint10.pdf',args.source.parent)
    generate_text_records(data,annexes,args.output_dir)
    readme_path=root/'README.md' if args.output_dir.resolve()==(root/'docs').resolve() else args.output_dir/'README.md'
    generate_readme(data,readme_path)
    print('HTML/PDF generados desde '+str(args.source))
    print('Versión preparada: '+data['release']['version']+' | '+data['release']['status'])


if __name__=='__main__':
    main()
