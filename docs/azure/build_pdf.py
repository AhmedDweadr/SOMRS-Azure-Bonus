"""Render Azure_Bonus_Report.md to PDF (Markdown -> HTML -> WeasyPrint).
Usage: python3 docs/azure/build_pdf.py   ->  docs/azure/Azure_Bonus_Report.pdf"""
import pathlib
import markdown
import weasyprint

here = pathlib.Path(__file__).resolve().parent
src, out = here / "Azure_Bonus_Report.md", here / "Azure_Bonus_Report.pdf"
body = markdown.markdown(src.read_text(encoding="utf-8"), extensions=["tables", "fenced_code"])
css = """
@page { size: A4; margin: 15mm 15mm 16mm 15mm;
  @bottom-center { content: "SOMRS on Azure · " counter(page) " / " counter(pages); font-size: 8pt; color: #8a96a5; } }
body { font-family: "DejaVu Sans", sans-serif; font-size: 8.8pt; line-height: 1.38; color: #1d2733; }
h1 { font-size: 16pt; color: #1f4e79; margin: 0 0 4pt; }
h2 { font-size: 11.5pt; color: #1f4e79; border-bottom: 1.5px solid #1f4e79; padding-bottom: 2pt; margin: 12pt 0 5pt; }
p { margin: 0 0 5pt; } ul { margin: 0 0 5pt; padding-left: 14pt; } li { margin-bottom: 2pt; }
code { font-family: "DejaVu Sans Mono", monospace; font-size: 7.8pt; background: #f1f4f8; padding: 0 2px; }
table { border-collapse: collapse; width: 100%; margin: 4pt 0 7pt; font-size: 7.8pt; }
th { background: #1f4e79; color: #fff; text-align: left; padding: 3pt 4pt; }
td { border: 1px solid #d5dce5; padding: 3pt 4pt; vertical-align: top; }
tr:nth-child(even) td { background: #f7f9fc; }
img { width: 100%; margin: 4pt 0; }
"""
html = f"<html><head><meta charset='utf-8'><style>{css}</style></head><body>{body}</body></html>"
doc = weasyprint.HTML(string=html, base_url=str(here)).render()
doc.write_pdf(out)
print(out, len(doc.pages), "pages")
