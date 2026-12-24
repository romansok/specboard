# Specboard

אפליקציית מק לניהול משימות וכתיבת מפרטים, עם ממשק באנגלית ותמיכה מלאה בכתיבה בעברית. Swift, SwiftUI ו-SQLite, בלי תלויות חיצוניות.

- בנייה: `./build.sh` יוצר את `Specboard.app` (מספיקים Command Line Tools של Apple)
- בדיקות: `swift run CoreCheck`
- הנתונים: `~/Library/Application Support/Specboard/specboard.sqlite`
- ייבוא מפרטים: File ← Import Specs… טוען קובצי `.md` או תיקייה שלמה (כולל תיקיות משנה) לפרויקט שבוחרים. שם הקובץ הופך לשם המפרט
- API מקומי: פעיל כל עוד האפליקציה פתוחה. התיעוד ב-[docs/API.md](docs/API.md)
- הרצה עם נתונים נפרדים: `open --env SPECBOARD_DATA_DIR=/path Specboard.app`

## מבנה הקוד

- `Sources/Core`: הנתונים והכללים, בלי ממשק. כל שינוי עובר דרך `Store`, שבודק תקינות, שומר ל-SQLite וזורק `StoreError` או `DatabaseError` אם השינוי נדחה
- `Sources/API`: שרת ה-API המקומי. עובד מול אותו `Store` של הממשק, ולכן שינויים מופיעים מיד
- `Sources/Specboard`: הממשק. פעולות של המשתמש עוברות דרך `ui.attempt`, שמציג את השגיאה
- `Sources/CoreCheck`: הבדיקות

## בנייה ב-GitHub

כל push ל-`main` וכל pull request מריצים את הבדיקות ובונים את האפליקציה. הקובץ המוכן, `Specboard.zip`, נמצא בעמוד ההרצה בלשונית Actions, תחת Artifacts. הבנייה מיועדת למק עם מעבד Apple.

האפליקציה לא מאושרת על ידי Apple (notarization), ולכן אחרי הורדה macOS יחסום את הפתיחה הראשונה. אפשר לאשר אותה ב-System Settings ← Privacy & Security ← Open Anyway.
