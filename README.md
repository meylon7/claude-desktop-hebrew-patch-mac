# Claude Desktop Hebrew RTL Patch — macOS

תיקון לאפליקציית Claude Desktop על macOS שמסדר את כיוון הטקסט (RTL) לעברית וערבית, בלי לשבור קוד או טקסט באנגלית.

זוהי גרסה משופרת של [claude-desktop-hebrew-patch-mac](https://github.com/dolev144/claude-desktop-hebrew-patch-mac) עם תיקונים בביצועים, אבטחה ויציבות.

## מה השתפר ביחס לגרסה המקורית

| | מקור | כאן |
|---|---|---|
| **ביצועים** | MutationObserver סורק את כל המסמך כל 80ms | delta-only: מעבד רק תת-עצים שהשתנו, ב-rAF batching |
| **Code selector** | `[class*='code']` רחב מדי, תופס false-positives | רק `pre, code, kbd, samp, .cm-editor, .cm-content, .cm-line` |
| **CSS scope** | rules גלובליים שמשפיעים גם על אנגלית טהורה | הכל מקופץ ל-`[dir="rtl"]` |
| **Inline code בעברית** | LTR בכוח — שובר את זרימת המשפט | `unicode-bidi: isolate` — זורם נכון בתוך המשפט |
| **באג `li.value`** | קרא את `el.value` שעל `<li>` מחזיר מספר, לא טקסט | בודק `tagName` לפני שניגש ל-`.value` |
| **npm install** | בכל הרצה (גם supply-chain risk) | פעם אחת ב-cache, `--ignore-scripts` |
| **גרסת `@electron/asar`** | האחרונה תמיד | פינוי גרסה (`4.2.0`) |
| **sudo prompts** | מפוזרים בכל הסקריפט | פעם אחת בהתחלה עם keepalive |
| **Launch verify** | `sleep 8` קשיח | polling עד 12 שניות + בדיקה שהתהליך לא נפל |
| **Rollback** | רק כששגיאת launch | trap על כל יציאה כושלת, רולבק אוטומטי |
| **Quarantine xattr** | לא טופל | מוסר אחרי resign |

## דרישות

- macOS (Apple Silicon או Intel)
- Claude Desktop ב-`/Applications/Claude.app` (או נתיב אחר — תעביר כארגומנט)
- Node.js + npm
  - אם אין: `brew install node` או הורדה מ-https://nodejs.org/

## התקנה

```bash
git clone https://github.com/<your-username>/claude-desktop-hebrew-patch-mac.git
cd claude-desktop-hebrew-patch-mac
chmod +x install-claude-rtl.sh uninstall-claude-rtl.sh
./install-claude-rtl.sh
```

או לנתיב מותאם:

```bash
./install-claude-rtl.sh /Applications/Claude.app
```

הסקריפט:
1. דורש sudo פעם אחת (עם keepalive, אין שאלות חוזרות באמצע)
2. סוגר את Claude
3. מגבה את `app.asar`, את כל `Info.plist`, ואת `app.asar.unpacked` אם קיים — תחת `~/Library/Application Support/ClaudeRTL/backups/<timestamp>/`
4. מתקין `@electron/asar@4.2.0` ב-cache (פעם אחת בלבד, מוחזר בריצות הבאות)
5. פותח את ה-asar, מזריק את ה-shim, אורז מחדש
6. מחשב hash חדש, מעדכן את כל ה-`ElectronAsarIntegrity` ב-Info.plist
7. חותם מחדש עם ad-hoc signature (`codesign --force --deep --sign -`)
8. מסיר quarantine attributes
9. מפעיל את Claude, מוודא שהוא נשאר חי 4 שניות
10. אם משהו נכשל בכל שלב — rollback אוטומטי לגיבוי

## שחזור

```bash
./uninstall-claude-rtl.sh
```

מחזיר את הגיבוי האחרון. לשחזור גיבוי ספציפי:

```bash
./uninstall-claude-rtl.sh /Applications/Claude.app ~/Library/Application\ Support/ClaudeRTL/backups/20260527-153012
```

## אחרי עדכון של Claude

עדכון של Claude מחליף את `app.asar` ומאפס את ה-integrity hash. ה-shim ייעלם.

הפתרון: להריץ שוב את `./install-claude-rtl.sh`. הסקריפט יזהה את הגרסה החדשה ויעשה patch מחדש.

(הסקריפט תוכנן להיות idempotent — אם תריץ אותו פעמיים על אותה גרסה, הוא יזהה שכבר תוקנה ולא יזריק שוב.)

## מה ה-shim עושה

- מזהה תווי RTL (עברית, ערבית, Hebrew Presentation Forms, Arabic Supplement)
- מחיל `dir="rtl"` רק על אלמנטים שמכילים עברית, לא על תוכן אנגלי
- שומר בלוקים של קוד (`<pre>`, `<code>`, CodeMirror editor) ב-LTR
- inline `<code>` בתוך פסקה עברית מקבל `unicode-bidi: isolate` — זורם נכון
- ב-textarea / contenteditable, עוקב כיוון לפי "first strong character" בכל הקלדה
- מאזין ל-DOM mutations רק על תת-עצים שהשתנו (delta-only)

## מבנה הקבצים

```
claude-rtl-mac/
├── rtl-patch.js              # ה-shim שמוזרק לתוך ה-renderer
├── install-claude-rtl.sh     # התקנה
├── uninstall-claude-rtl.sh   # שחזור
└── README.md                 # הקובץ הזה
```

## מגבלות ידועות

- **ad-hoc signing**: אחרי ה-patch, ה-binary של Claude כבר לא חתום בחתימה המקורית של Anthropic. זה לא מפריע ל-Gatekeeper כי הסקריפט עושה `codesign --force --deep --sign -` ומסיר quarantine. אבל למשתמשי MDM / corporate environments — שווה לבדוק שאין מדיניות שדורשת חתימת dev-id ספציפית.
- **עדכונים**: כל עדכון של Claude מחייב הרצה מחדש של הסקריפט.
- **טוקנים של רנדור**: ייתכן שעדכון של Claude ישנה את שמות הקבצים ב-`.vite/build/` או `.vite/renderer/`. הסקריפט כולל fallback ל-detection של bundles גדולים, אבל אם הוא לא מוצא target, יציין שגיאה ויעשה rollback.

## אבטחה

- `npm install --ignore-scripts` — אין הרצת lifecycle hooks מ-dependencies
- פינוי גרסה של `@electron/asar` (לא "latest" שיכול להשתנות)
- כל הקבצים בגיבוי נשמרים תחת `~/Library/Application Support/ClaudeRTL/` — לא `/tmp` שיכול להיות נגיש לתהליכים אחרים
- ה-patch לא משדר מידע ל-network, לא נוגע בקרדנציאלים, לא משנה הגדרות מערכת מחוץ ל-Claude.app
