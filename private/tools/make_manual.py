"""Build a PDF manual from a Markdown file.

  python private/tools/make_manual.py [SRC.md] [OUT.pdf]

Defaults: docs/manual/manual.md -> docs/manual.pdf. Screenshots come from shots/ next to
the source. The title page's first line is also the page footer and the PDF's title.
Needs reportlab (pip install reportlab) and Pillow.

The source is a small Markdown subset:
  % Title / % subtitle / % note       the title page (the first three lines)
  # Chapter, ## Section               headings (in the contents and the PDF outline;
                                      each chapter starts a page)
  paragraphs, "- " bullets, "1. " numbered items (continued by indented lines)
  | tables | with a header row and a |---| line
  **bold**, `code`
  [SCREENSHOT: name | caption]        shots/name.png if it exists, else a labelled
                                      placeholder box (so the text can come first)

Screenshots: a picture SHOT_WIDTH pixels wide (default 1280) fills the column; narrower
ones (crops) keep the same scale, so a crop's text is the same size as the full screen's.
Xemu's screenshots aren't at the MEGA65's pixel aspect: scale them first, e.g. 640x200
to 1280x750 (2 x 3.75). The placeholder box is PLACEHOLDER_ASPECT (640:375) high.
"""
import os
import re
import sys

from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.platypus import (CondPageBreak, Image, KeepTogether, ListFlowable, ListItem, PageBreak, Paragraph,
                                SimpleDocTemplate, Spacer, Table, TableStyle)
from reportlab.platypus.tableofcontents import TableOfContents

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(ROOT, 'docs', 'manual', 'manual.md')
OUT = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else os.path.join(ROOT, 'docs', 'manual.pdf')
SHOTS = os.path.join(os.path.dirname(SRC), 'shots')
SHOT_WIDTH = 1280
PLACEHOLDER_ASPECT = 375 / 640

ACCENT = colors.HexColor('#1f3a93')
SS = getSampleStyleSheet()
ST = {
    'body': ParagraphStyle('body', parent=SS['BodyText'], fontName='Helvetica', fontSize=10,
                           leading=14, spaceAfter=6),
    'h1': ParagraphStyle('h1', parent=SS['Heading1'], fontName='Helvetica-Bold', fontSize=18,
                         leading=22, textColor=ACCENT, spaceBefore=0, spaceAfter=10),
    'h2': ParagraphStyle('h2', parent=SS['Heading2'], fontName='Helvetica-Bold', fontSize=13,
                         leading=16, textColor=ACCENT, spaceBefore=10, spaceAfter=6),
    'cell': ParagraphStyle('cell', fontName='Helvetica', fontSize=9, leading=12),
    'cellh': ParagraphStyle('cellh', fontName='Helvetica-Bold', fontSize=9, leading=12,
                            textColor=colors.white),
    'caption': ParagraphStyle('caption', fontName='Helvetica-Oblique', fontSize=9, leading=12,
                              alignment=TA_CENTER, textColor=colors.HexColor('#444444'),
                              spaceBefore=3, spaceAfter=10),
    'title': ParagraphStyle('title', fontName='Helvetica-Bold', fontSize=32, leading=38,
                            alignment=TA_CENTER, textColor=ACCENT),
    'subtitle': ParagraphStyle('subtitle', fontName='Helvetica', fontSize=16, leading=22,
                               alignment=TA_CENTER),
    'note': ParagraphStyle('note', fontName='Helvetica-Oblique', fontSize=11, leading=16,
                           alignment=TA_CENTER, textColor=colors.HexColor('#666666')),
}
FOOTER = ''


def inline(text):
    """**bold**, `code`, and the XML specials"""
    text = text.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
    text = re.sub(r'\*\*(.+?)\*\*', r'<b>\1</b>', text)
    text = re.sub(r'`(.+?)`', r'<font face="Courier">\1</font>', text)
    return text


class Doc(SimpleDocTemplate):
    def afterFlowable(self, f):
        if isinstance(f, Paragraph) and f.style.name in ('h1', 'h2'):
            level = 0 if f.style.name == 'h1' else 1
            key = 'h%d' % id(f)
            self.canv.bookmarkPage(key)
            self.notify('TOCEntry', (level, f.getPlainText(), self.page, key))
            self.canv.addOutlineEntry(f.getPlainText(), key, level=level)


def page_frame(canvas, doc):
    canvas.saveState()
    canvas.setFont('Helvetica', 8)
    canvas.setFillColor(colors.HexColor('#666666'))
    canvas.drawString(20 * mm, 12 * mm, FOOTER)
    canvas.drawRightString(A4[0] - 20 * mm, 12 * mm, 'page %d' % doc.page)
    canvas.restoreState()


def screenshot(name, caption, width):
    path = os.path.join(SHOTS, name + '.png')
    if os.path.exists(path):
        from PIL import Image as PILImage
        iw, ih = PILImage.open(path).size
        scale = min(width / SHOT_WIDTH, width / iw)
        pic = Image(path, width=iw * scale, height=ih * scale)
    else:
        pic = Table([[Paragraph('<b>Screenshot to come</b><br/>%s<br/><font face="Courier" size="8">'
                                'shots/%s.png</font>' % (inline(caption), name),
                                ParagraphStyle('ph', fontName='Helvetica', fontSize=10, leading=14,
                                               alignment=TA_CENTER, textColor=colors.HexColor('#555555')))]],
                    colWidths=[width], rowHeights=[width * PLACEHOLDER_ASPECT])
        pic.setStyle(TableStyle([
            ('BACKGROUND', (0, 0), (-1, -1), colors.HexColor('#e6e8ee')),
            ('BOX', (0, 0), (-1, -1), 0.8, colors.HexColor('#9aa0b0')),
            ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
        ]))
    return KeepTogether([pic, Paragraph(inline(caption), ST['caption'])])


def table(rows, width):
    head, body = rows[0], rows[1:]
    data = [[Paragraph(inline(c), ST['cellh']) for c in head]]
    data += [[Paragraph(inline(c), ST['cell']) for c in r] for r in body]
    n = len(head)
    # the first column narrower when there are several
    if n == 1:
        widths = [width]
    else:
        first = width * (0.28 if n == 2 else 0.22)
        widths = [first] + [(width - first) / (n - 1)] * (n - 1)
    t = Table(data, colWidths=widths, repeatRows=1)
    t.setStyle(TableStyle([
        ('BACKGROUND', (0, 0), (-1, 0), ACCENT),
        ('ROWBACKGROUNDS', (0, 1), (-1, -1), [colors.white, colors.HexColor('#f2f4f8')]),
        ('GRID', (0, 0), (-1, -1), 0.4, colors.HexColor('#c0c4d0')),
        ('VALIGN', (0, 0), (-1, -1), 'TOP'),
        ('TOPPADDING', (0, 0), (-1, -1), 3),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 3),
    ]))
    return t


def parse(lines, title, width):
    story = []
    i = len(title)
    # the title page and the contents
    story += [Spacer(1, 60 * mm), Paragraph(inline(title[0]), ST['title']), Spacer(1, 8 * mm)]
    if len(title) > 1:
        story.append(Paragraph(inline(title[1]), ST['subtitle']))
    if len(title) > 2:
        story += [Spacer(1, 6 * mm), Paragraph(inline(title[2]), ST['note'])]
    story.append(PageBreak())
    toc = TableOfContents()
    toc.levelStyles = [
        ParagraphStyle('toc0', fontName='Helvetica-Bold', fontSize=11, leading=16, leftIndent=0),
        ParagraphStyle('toc1', fontName='Helvetica', fontSize=10, leading=13, leftIndent=14),
    ]
    story += [Paragraph('Contents', ParagraphStyle('contents', parent=ST['h1'])), toc]

    para = []

    def flush():
        if para:
            story.append(Paragraph(inline(' '.join(para)), ST['body']))
            para.clear()

    while i < len(lines):
        line = lines[i].rstrip()
        if not line.strip():
            flush()
            i += 1
            continue
        if line.startswith('# '):
            flush()
            story.append(PageBreak())
            story.append(Paragraph(inline(line[2:]), ST['h1']))
            i += 1
            continue
        if line.startswith('## '):
            flush()
            # not alone at the foot of a page: room for what follows (a picture, or some lines)
            nxt = next((l for l in lines[i + 1:] if l.strip()), '')
            need = 95
            if nxt.startswith('[SCREENSHOT'):
                need = width * 0.85 * PLACEHOLDER_ASPECT + 60
            elif nxt.startswith('|'):       # a short table: all of it
                k = n = lines.index(nxt, i)
                while n < len(lines) and lines[n].startswith('|'):
                    n += 1
                need = 45 + 22 * min(n - k, 12)
            story.append(CondPageBreak(need))
            story.append(Paragraph(inline(line[3:]), ST['h2']))
            i += 1
            continue
        m = re.match(r'\[SCREENSHOT:\s*([\w-]+)\s*\|\s*(.+)\]$', line.strip())
        if m:
            flush()
            story.append(screenshot(m.group(1), m.group(2), width * 0.85))
            i += 1
            continue
        if line.startswith('|'):
            flush()
            rows = []
            while i < len(lines) and lines[i].startswith('|'):
                cells = [c.strip() for c in lines[i].strip().strip('|').split('|')]
                if not all(re.fullmatch(r':?-+:?', c) for c in cells):
                    rows.append(cells)
                i += 1
            t = table(rows, width)          # a short table stays whole; a long one may split
            story += [KeepTogether([t]) if len(rows) <= 11 else t, Spacer(1, 8)]
            continue
        m = re.match(r'(- |\d+\. )', line)
        if m:
            flush()
            numbered = m.group(1) != '- '
            items = []
            while i < len(lines) and re.match(r'(- |\d+\. )', lines[i]):
                text = re.sub(r'^(- |\d+\. )', '', lines[i].rstrip())
                i += 1
                while i < len(lines) and lines[i].startswith('  ') and lines[i].strip():
                    text += ' ' + lines[i].strip()
                    i += 1
                items.append(ListItem(Paragraph(inline(text), ST['body']), leftIndent=14))
            story.append(ListFlowable(items, bulletType='1' if numbered else 'bullet',
                                      start='1' if numbered else None, leftIndent=14,
                                      bulletFontSize=9 if not numbered else 10))
            continue
        para.append(line.strip())
        i += 1
    flush()
    return story


def main():
    global FOOTER
    lines = open(SRC, encoding='utf-8').read().split('\n')
    title = [l[1:].strip() for l in lines[:3] if l.startswith('%')]
    if not title:
        sys.exit('%s: the first line must be "%% Title"' % SRC)
    FOOTER = re.sub(r'[*`]', '', title[0])
    doc = Doc(OUT, pagesize=A4, leftMargin=20 * mm, rightMargin=20 * mm, topMargin=20 * mm,
              bottomMargin=22 * mm, title=FOOTER, author=FOOTER,
              subject=re.sub(r'[*`]', '', title[1]) if len(title) > 1 else FOOTER)
    width = A4[0] - 40 * mm
    story = parse(lines, title, width)
    doc.multiBuild(story, onFirstPage=lambda c, d: None, onLaterPages=page_frame)
    shots = set(re.findall(r'\[SCREENSHOT:\s*([\w-]+)', '\n'.join(lines)))
    have = {n for n in shots if os.path.exists(os.path.join(SHOTS, n + '.png'))}
    print('%s: %d pages; screenshots %d of %d (missing: %s)' % (
        os.path.relpath(OUT, ROOT), doc.page, len(have), len(shots), ', '.join(sorted(shots - have)) or '-'))


if __name__ == '__main__':
    sys.exit(main())
