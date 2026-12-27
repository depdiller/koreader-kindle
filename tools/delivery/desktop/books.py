"""Generate deterministic reader documents for desktop tests."""

import zipfile


def write_selection_pdf(path):
    pages = ("Anchorage begins the range.", "", "Midway continues the range.", "Harbour ends the range.")
    kids = " ".join(f"{4 + 2 * i} 0 R" for i in range(len(pages)))
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        f"<< /Type /Pages /Count {len(pages)} /Kids [{kids}] >>".encode(),
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    for i, line in enumerate(pages):
        content = b""
        if line:
            content = f"BT /F1 23 Tf 60 656 Td ({line}) Tj 0 -32 Td (A second line of print.) Tj ET\n".encode()
        objects.extend([
            (f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 540 720] "
             f"/Resources << /Font << /F1 3 0 R >> >> /Contents {5 + 2 * i} 0 R >>").encode(),
            f"<< /Length {len(content)} >>\nstream\n".encode() + content + b"endstream",
        ])
    pdf = bytearray(b"%PDF-1.4\n")
    offsets = []
    for i, obj in enumerate(objects, 1):
        offsets.append(len(pdf))
        pdf += f"{i} 0 obj\n".encode() + obj + b"\nendobj\n"
    xref = len(pdf)
    pdf += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    for offset in offsets:
        pdf += f"{offset:010d} 00000 n \n".encode()
    pdf += f"trailer << /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    path.write_bytes(pdf)


def write_selection_epub(path):
    chapters = {
        "start": '<p>Anchorage starts the selection.</p>'
                 '<p><a href="end.xhtml#landing">Gateway</a> links to the ending.</p>'
                 + "<p>The lighthouse marks a familiar part of the coast.</p>" * 25,
        "end": '<p id="landing">Harbour finishes the selection.</p>'
               '<p dir="rtl" lang="ar">مرفأ دفتر القراءة</p>'
               + "<p>The other side of the bay is visible here.</p>" * 25,
    }
    manifest = "".join(f'<item id="{name}" href="{name}.xhtml" media-type="application/xhtml+xml"/>'
                       for name in chapters)
    spine = "".join(f'<itemref idref="{name}"/>' for name in chapters)
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("mimetype", "application/epub+zip")
        archive.writestr("META-INF/container.xml", """
            <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
              <rootfiles><rootfile full-path="package.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>""")
        archive.writestr("package.opf", f"""
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:title>Selection journeys</dc:title>
                <dc:language>en</dc:language>
                <dc:identifier id="id">kindlehf-selection-fixture</dc:identifier>
              </metadata>
              <manifest>{manifest}</manifest>
              <spine>{spine}</spine>
            </package>""")
        for name, content in chapters.items():
            archive.writestr(f"{name}.xhtml", '<html xmlns="http://www.w3.org/1999/xhtml">'
                             f"<head><title>{name}</title></head><body>{content}</body></html>")


def write_test_book(workspace, vocabulary):
    fixture = workspace / "test-book.txt"
    fixture.write_text(
        ("A Reader went home. They run the inn. We march at dawn.\n\n"
         if vocabulary == "capture" else "A Reader opens a book to check how the highlight menu looks.\n\n")
        + "Anchorage marks the beginning of a longer passage.\n"
        + "The old navigation chart records the currents and rocks along the coast.\n" * 7
        + "Harbour marks the end of the passage.\n"
        + ("\nThe lighthouse keeper records the weather and checks the lamp.\n" * 24
           if vocabulary == "definition" else ""),
        encoding="utf-8",
    )
    return fixture
