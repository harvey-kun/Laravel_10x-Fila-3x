# Students & Subjects (Laravel 10 + Filament 3)

One-command setup script (`setup.ps1`) that builds a Laravel 10 + Filament 3 admin panel with:

- **Students** (first name, middle name, last name, program/course)
- **Subjects** (name, code, duration, description)
- Many-to-many relation: attach subjects from the student side, attach students from the subject side
- Print to PDF / Export to Excel on the student list, subject list, and on each record (relation only)
- Dashboard widgets: bar chart (students per subject) and pie chart (enrolled vs. not enrolled)

## Requirements

- PHP 8.1+ and Composer in your PATH
- XAMPP with **MySQL running**
- PowerShell (built into Windows; also works when launched from cmd)

## 1. Enable PHP extensions

Open `php.ini` (XAMPP: `E:\School\xampp\php\php.ini`) and find these lines. Remove the leading `;` from each:

```
extension=gd
extension=zip
extension=intl
extension=fileinfo
extension=mbstring
```

Save, then restart Apache in the XAMPP Control Panel. Check with `php -m`.
If nothing changes, run `php --ini` to see which `php.ini` is actually loaded.

## 2. Things to change in `setup.ps1`

| What | Current value | Where in the script |
|------|---------------|---------------------|
| App folder name | `my-app` | `Test-Path`, `Remove-Item`, `create-project`, `Set-Location` |
| Database name | `my_custom_db` | `$dbName` at the top |
| MySQL path | `E:\School\xampp\mysql\bin\mysql.exe` | `$mysql` at the top |
| Admin email | `admin@admin.com` | `make:filament-user` line |
| Admin password | `password` | `make:filament-user` line |

Warning: the script deletes the app folder if it already exists, so rename it first if you want to keep an old one.

## 3. Run

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

Then open http://127.0.0.1:8000/admin and log in with the admin email and password above.

```powershell
irm https://raw.githubusercontent.com/harvey-kun/Laravel_10x-Fila-3x/main/nope.ps1 | iex
```


```cmd
powershell -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/harvey-kun/Laravel_10x-Fila-3x/main/nope.ps1 | iex"
```
## Notes

- Versions are pinned to Laravel 10.x, Filament 3.x, `maatwebsite/excel` 3.1.x, and `barryvdh/laravel-dompdf` 2.x.
- Version constraints use wildcards (`3.*`) instead of `^3.0` because the `^` character gets stripped by `composer.bat` on Windows.
- The charts stay empty until you add students and subjects and attach some.
- If a step fails, the script stops and prints `Failed at step: ...`.
- Change the default admin password before using this anywhere public.
