"""Write the emails Supabase Auth sends, from the shared layout.

    python3 -m app.mail.build            # rewrite supabase/templates/*.html
    python3 -m app.mail.build --patch    # print the auth config PATCH body (JSON)
    python3 -m app.mail.build --preview DIR   # every email as .html and .txt

Run from ``ai-service/``. The HTML files are generated: edit ``messages.py`` or
``layout.py``, rebuild, commit (a test fails if they drift).
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

from app.mail import layout
from app.mail.messages import AUTH, welcome

TEMPLATES = Path(__file__).resolve().parents[3] / "supabase" / "templates"


def patch() -> dict[str, str]:
    body: dict[str, str] = {"smtp_sender_name": "Snoutbook"}
    for name, mail in AUTH.items():
        body[f"mailer_subjects_{name}"] = mail.subject
        body[f"mailer_templates_{name}_content"] = layout.html(mail)
    return body


def preview(out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    # Sample values in place of what Supabase fills in.
    sample = {
        "{{ .SiteURL }}": layout.SITE,
        "{{ .TokenHash }}": "pkce_3f9a1c7e5b2d4810a6c4e9d27b81f05c",
        "{{ .Token }}": "48213907",
        "{{ .Email }}": "asha@example.com",
        "{{ .NewEmail }}": "asha.rao@example.com",
    }
    for name, mail in {**AUTH, "welcome": welcome("asha@example.com")}.items():
        for ext, body in (("html", layout.html(mail)), ("txt", layout.text(mail))):
            for k, v in sample.items():
                body = body.replace(k, v)
            (out / f"{name}.{ext}").write_text(body, encoding="utf-8")


def main(argv: list[str]) -> int:
    if argv[:1] == ["--patch"]:
        print(json.dumps(patch()))
    elif argv[:1] == ["--preview"] and len(argv) == 2:
        preview(Path(argv[1]))
    elif not argv:
        for name, mail in AUTH.items():
            (TEMPLATES / f"{name}.html").write_text(layout.html(mail), encoding="utf-8")
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
