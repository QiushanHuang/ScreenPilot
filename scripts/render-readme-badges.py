#!/usr/bin/env python3
"""Render the links in both halves of the README without remote badge services."""
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs/images/badges"
VERSION = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
PALETTE = {
    # Background, label, icon, border.
    "primary": ("#096c59", "#ffffff", "#a5f5dc", "#075f4e"),
    "nav": ("#152c35", "#f1fffc", "#81efcd", "#274650"),
    "link": ("#eef6f4", "#143e39", "#08725e", "#c5dbd5"),
}
ICONS = {
    "globe": '<circle cx="10" cy="10" r="8"/><path d="M2 10h16M10 2c-4.8 4.9-4.8 11.1 0 16 4.8-4.9 4.8-11.1 0-16Z"/>',
    "download": '<path d="M10 2v10M6 8l4 4 4-4M3 12v3q0 2 2 2h10q2 0 2-2v-3"/>',
    "desktop": '<rect x="2" y="3" width="16" height="11" rx="2"/><path d="M10 14v3M6 17h8"/>',
    "window": '<rect x="2" y="3" width="16" height="14" rx="2"/><path d="M2 7h16M7 7v10"/>',
    "menu": '<rect x="2" y="2.5" width="16" height="4.5" rx="1.6"/><path d="M5 11h10M5 15h7"/>',
    "moon": '<path d="M16.9 12.4A7.6 7.6 0 0 1 7.6 3.1a7.6 7.6 0 1 0 9.3 9.3Z"/>',
    "shield": '<path d="M10 2 3 5v4c0 4.4 3.7 7.5 7 9 3.3-1.5 7-4.6 7-9V5Z"/><path d="m7 10 2 2 4-4"/>',
    "news": '<rect x="3" y="2.5" width="14" height="15" rx="2"/><path d="M6.5 6.5h7M6.5 10h7M6.5 13.5H11"/>',
    "code": '<path d="m6 5-4 5 4 5m8-10 4 5-4 5m-3-12-2 14"/>',
    "book": '<path d="M10 17c-1.6-1.8-5-2-8-1.5v-12c3-.6 6.4-.2 8 1.5 1.6-1.7 5-2.1 8-1.5v12c-3-.5-6.4-.3-8 1.5ZM10 5v12"/>',
    "switch": '<path d="M2 6h15l-4-4M18 14H3l4 4"/>',
    "photo": '<rect x="2" y="3" width="16" height="14" rx="2"/><circle cx="7" cy="7.5" r="1.5"/><path d="m3 15 4-4 2 2 4-5 5 6"/>',
    "check": '<circle cx="10" cy="10" r="8"/><path d="m6 10 3 3 5-6"/>',
    "up": '<path d="M3 3h14M5 11l5-5 5 5M10 6v12"/>',
}

# Widths include icon, internal margins and space for fallback system fonts.
BADGES = [
    ("english", "English", 126, "globe", "nav"),
    ("chinese", "简体中文", 126, "globe", "nav"),
    ("version", f"v{VERSION}", 119, "news", "link"),
    ("mac-dmg", "Mac DMG", 120, "download", "primary"),
    ("mac-zip", "Mac ZIP", 111, "download", "link"),
    ("windows", "Windows ZIP", 142, "download", "primary"),
    ("sha256", "SHA-256", 114, "shield", "link"),
    ("source", "Windows source", 159, "code", "link"),
    ("source-zh", "Windows 源码", 146, "code", "link"),
    ("notes", "Release notes", 146, "news", "link"),
    ("notes-zh", "更新说明", 109, "news", "link"),
    ("preview", "Still image", 126, "photo", "link"),
    ("preview-zh", "静态图", 122, "photo", "link"),
    ("menu", "Menu bar", 117, "menu", "link"),
    ("menu-zh", "菜单栏", 122, "menu", "link"),
    ("workspace", "Dashboard", 129, "window", "link"),
    ("workspace-zh", "主窗口", 122, "window", "link"),
    ("sleep", "Sleep settings", 146, "moon", "link"),
    ("sleep-zh", "睡眠与恢复", 124, "moon", "link"),
    ("controls", "Display controls", 157, "book", "link"),
    ("controls-zh", "屏幕控制指南", 138, "book", "link"),
    ("hosts", "Host setup", 127, "switch", "link"),
    ("hosts-zh", "主机切换指南", 138, "switch", "link"),
    ("build", "Build & test", 132, "code", "link"),
    ("build-zh", "构建与测试", 124, "code", "link"),
    ("ci", "Build history", 140, "check", "link"),
    ("ci-zh", "构建记录", 109, "check", "link"),
    ("license", "License", 105, "news", "link"),
    ("license-zh", "使用许可", 109, "news", "link"),
    ("top", "Back to top", 132, "up", "nav"),
    ("top-zh", "回到顶部", 109, "up", "nav"),
]


def badge(label, width, icon, theme):
    background, foreground, glyph, stroke = PALETTE[theme]
    title = escape(label)
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="32" viewBox="0 0 {width} 32" role="img" aria-label="{title}">
  <title>{title}</title>
  <rect x=".5" y=".5" width="{width-1}" height="31" rx="8" fill="{background}" stroke="{stroke}"/>
  <g transform="translate(10,7) scale(.9)" fill="none" stroke="{glyph}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">{ICONS[icon]}</g>
  <text x="{(width+23)/2:g}" y="21" font-family="-apple-system,BlinkMacSystemFont,Segoe UI,Arial,PingFang SC,Microsoft YaHei,sans-serif" font-weight="600" font-size="13" text-anchor="middle" fill="{foreground}">{title}</text>
</svg>
'''


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for name, *spec in BADGES:
        (OUT / (name + ".svg")).write_text(badge(*spec), encoding="utf-8")
    print(f"{len(BADGES)} badges in {OUT.relative_to(ROOT)}")
