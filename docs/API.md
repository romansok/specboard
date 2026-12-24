# Specboard API

API מקומי לקריאה ולעריכה של פרויקטים, משימות ומפרטים. הוא רץ בתוך האפליקציה, ולכן:

- הוא זמין רק כשהאפליקציה פתוחה, ורק לתוכנות שרצות על אותו מק.
- כל שינוי נשמר מיד ומופיע מיד על המסך, גם אם הפריט פתוח לעריכה.
- אותם כללים חלים על ה-API ועל הממשק.

## חיבור

הכתובת והמפתח נמצאים בקובץ שהאפליקציה כותבת בכל הפעלה:

```
~/Library/Application Support/Specboard/api.json
```

```json
{
  "key" : "<access key>",
  "url" : "http://127.0.0.1:4747/v1"
}
```

כדאי לקרוא את הקובץ לפני כל התחברות ולא לקבע את הכתובת בקוד: אם הפורט 4747 תפוס, האפליקציה בוחרת פורט פנוי אחר. המפתח נשאר קבוע בין הפעלות. כדי להחליף אותו, סוגרים את האפליקציה, מוחקים את הקובץ ופותחים אותה שוב.

אותם פרטים נמצאים גם בתפריט **API** באפליקציה. המפתח נותן גישה מלאה לכל הנתונים, אז אין לשתף אותו או לשמור אותו ב-git.

כל בקשה חייבת לכלול את המפתח:

```bash
F=~/Library/Application\ Support/Specboard/api.json
URL=$(plutil -extract url raw -o - "$F")
KEY=$(plutil -extract key raw -o - "$F")

curl "$URL/projects" -H "Authorization: Bearer $KEY"
```

## הפעולות

| פעולה | כתובת | תוצאה |
|---|---|---|
| `GET` | `/v1` | בדיקת חיבור |
| `GET` | `/v1/projects` | כל הפרויקטים |
| `POST` | `/v1/projects` | פרויקט חדש |
| `GET` `PATCH` `DELETE` | `/v1/projects/{project}` | פרויקט אחד |
| `GET` | `/v1/projects/{project}/tasks` | המשימות של פרויקט |
| `POST` | `/v1/projects/{project}/tasks` | משימה חדשה |
| `GET` `PATCH` `DELETE` | `/v1/tasks/{task}` | משימה אחת |
| `GET` | `/v1/projects/{project}/specs` | המפרטים של פרויקט |
| `POST` | `/v1/projects/{project}/specs` | מפרט חדש |
| `GET` `PATCH` `DELETE` | `/v1/specs/{spec}` | מפרט אחד |

- `{project}` הוא ה-`id` או המפתח, למשל `WEB`.
- `{task}` הוא ה-`id` או המפתח, למשל `WEB-5`.
- `{spec}` הוא ה-`id`.

כללים משותפים:

- גוף הבקשה והתשובה הם JSON ב-UTF-8, עד 10MB לבקשה.
- `POST` מחזיר `201` עם הרשומה שנוצרה. `GET` ו-`PATCH` מחזירים `200` עם הרשומה המלאה. `DELETE` מחזיר `204` בלי גוף.
- `PATCH` משנה רק את השדות שנשלחו. אם אחד מהם לא תקין, שום דבר לא משתנה.
- שדה או מסנן לא מוכר נדחה, כדי ששגיאת כתיב לא תעבור בשקט.
- **מחיקה היא סופית, בלי אישור ובלי ביטול.**

## פרויקטים

```json
{"id": "4E08EEDB-…", "key": "WS", "name": "אתר חדש"}
```

| שדה | יצירה | עריכה | הסבר |
|---|---|---|---|
| `name` | חובה | כן | שורה אחת, לא ריק |
| `key` | רשות | לא | 1 עד 6 אותיות אנגליות גדולות או ספרות, ייחודי. אם לא נשלח, נבחר לפי השם |

```bash
curl -X POST "$URL/projects" -H "Authorization: Bearer $KEY" -d '{"name":"אתר חדש","key":"WEB"}'
```

מחיקת פרויקט מוחקת גם את כל המשימות והמפרטים שלו.

## משימות

```json
{
  "id": "65E7F3A8-…",
  "key": "WS-1",
  "projectId": "4E08EEDB-…",
  "title": "כפתור כניסה",
  "description": "",
  "status": "todo",
  "priority": "high",
  "type": "feature",
  "labels": ["ui"],
  "specId": "9C4965C0-…",
  "createdAt": "2026-12-24T14:12:21.573Z",
  "updatedAt": "2026-12-24T14:12:21.573Z"
}
```

| שדה | ערכים | ברירת מחדל ביצירה |
|---|---|---|
| `title` | שורה אחת, לא ריק | חובה |
| `description` | טקסט חופשי | ריק |
| `status` | `backlog`, `todo`, `in_progress`, `done` | `todo` |
| `priority` | `low`, `medium`, `high`, `urgent` | `medium` |
| `type` | `task`, `feature`, `bug`, `research` | `task` |
| `labels` | רשימת מחרוזות, בלי פסיקים. מחליפה את כל הרשימה הקיימת | `[]` |
| `specId` | `id` של מפרט באותו פרויקט, או `null` לביטול הקישור | `null` |

אפשר לשלוח את כל השדות האלה גם ב-`PATCH`, ובנוסף:

- `before`: מיקום בעמודה. מקבל משימה מאותה עמודה, והמשימה הנערכת תעבור לפניה. `null` מעביר לסוף העמודה. כשמשנים `status` בלי `before`, המשימה עוברת לסוף העמודה החדשה.
- `ifUpdatedAt`: הגנה מפני דריסה, ראו בהמשך.

```bash
# משימה חדשה
curl -X POST "$URL/projects/WEB/tasks" -H "Authorization: Bearer $KEY" \
  -d '{"title":"כפתור כניסה","priority":"high","labels":["ui"]}'

# העברה ל-Done
curl -X PATCH "$URL/tasks/WEB-1" -H "Authorization: Bearer $KEY" -d '{"status":"done"}'

# העברה לפני משימה אחרת באותה עמודה
curl -X PATCH "$URL/tasks/WEB-3" -H "Authorization: Bearer $KEY" -d '{"before":"WEB-2"}'
```

הרשימה מסודרת לפי העמודות, ובתוך כל עמודה לפי הסדר בלוח. מסננים, שאפשר לשלב: `status`, `specId`, `search` (מחפש במפתח, בכותרת, בתיאור ובתוויות):

```bash
curl -G "$URL/projects/WEB/tasks" -H "Authorization: Bearer $KEY" \
  -d status=todo --data-urlencode "search=כניסה"
```

## מפרטים

```json
{
  "id": "9C4965C0-…",
  "projectId": "4E08EEDB-…",
  "title": "התחברות",
  "body": "## מטרה\nכניסה עם Google",
  "status": "draft",
  "createdAt": "2026-12-24T14:12:21.520Z",
  "updatedAt": "2026-12-24T14:12:21.520Z"
}
```

| שדה | ערכים | ברירת מחדל ביצירה |
|---|---|---|
| `title` | שורה אחת, לא ריק | חובה |
| `body` | Markdown | תבנית המפרט של האפליקציה. למפרט ריק שולחים `""` |
| `status` | `draft`, `ready`, `implemented` | `draft` |

```bash
curl -X POST "$URL/projects/WEB/specs" -H "Authorization: Bearer $KEY" \
  -d '{"title":"התחברות","body":"## מטרה\nכניסה עם Google"}'
```

- **הרשימה לא כוללת את `body`**, כדי שתישאר קצרה. את הטקסט קוראים עם `GET /v1/specs/{spec}`.
- הרשימה מסודרת מהחדש לישן. מסננים: `status`, `search` (מחפש בכותרת ובטקסט).
- `body` ב-`PATCH` מחליף את כל הטקסט.
- מחיקת מפרט לא מוחקת את המשימות המקושרות, רק מבטלת את הקישור.

## הגנה מפני דריסה

אפשר לערוך באפליקציה בזמן שתוכנה אחרת עובדת דרך ה-API. כדי לא לדרוס שינוי שנעשה בינתיים, שולחים ב-`PATCH` של משימה או מפרט את ה-`updatedAt` מהקריאה האחרונה:

```bash
curl -X PATCH "$URL/specs/$SPEC" -H "Authorization: Bearer $KEY" \
  -d '{"body":"טקסט חדש","ifUpdatedAt":"2026-12-24T14:12:21.520Z"}'
```

אם הרשומה השתנתה מאז, התשובה היא `409` ושום דבר לא נשמר. קוראים שוב, משלבים את השינוי ומנסים שוב. מומלץ בכל עריכה של `body` או `description`. בלי השדה הזה, העריכה האחרונה קובעת.

## שגיאות

```json
{"error": {"code": "not_found", "message": "The task no longer exists."}}
```

`code` קבוע ומיועד לקוד. `message` מיועד לקריאה ועשוי להשתנות.

| סטטוס | `code` | משמעות |
|---|---|---|
| 400 | `invalid` | שדה, ערך או מסנן לא תקין |
| 401 | `unauthorized` | המפתח חסר או שגוי |
| 404 | `not_found` | הרשומה או הכתובת לא קיימת |
| 405 | `method_not_allowed` | הפעולה לא נתמכת בכתובת הזו |
| 409 | `conflict` | מפתח פרויקט תפוס, או שהרשומה השתנתה מאז `ifUpdatedAt` |
| 411 | `invalid` | חסר `Content-Length` (אין תמיכה ב-chunked) |
| 413 | `too_large` | הבקשה גדולה מ-10MB |
| 431 | `invalid` | כותרות הבקשה גדולות מדי |
| 500 | `storage` | השמירה לדיסק נכשלה, והשינוי לא בוצע |

אם החיבור עצמו נדחה, האפליקציה כנראה סגורה.
