# ============================================================
# Laravel 10 + Filament 3 : Students <-> Subjects (many-to-many)
# Run with:  powershell -ExecutionPolicy Bypass -File .\setup.ps1
# Requirements: XAMPP MySQL running, composer + php in PATH
# ============================================================
$ErrorActionPreference = 'Continue'

function Find-MySql {
    $cmd = Get-Command mysql.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        'C:\Program Files\MySQL\MySQL Server *\bin\mysql.exe',
        'C:\Program Files\MariaDB *\bin\mysql.exe'
    )
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Root })) {
        $candidates += "${drive}xampp\mysql\bin\mysql.exe"
        $candidates += "${drive}*\xampp\mysql\bin\mysql.exe"
        $candidates += "${drive}laragon\bin\mysql\*\bin\mysql.exe"
        $candidates += "${drive}wamp64\bin\mysql\*\bin\mysql.exe"
    }
    foreach ($c in $candidates) {
        $hit = Get-ChildItem $c -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

# ---------- Questions ----------
$mysql = Find-MySql
if ($mysql) {
    Write-Host "MySQL auto-detected: $mysql" -ForegroundColor Green
    $ans = Read-Host "Press Enter to use it, or type another path to mysql.exe"
    if ($ans) { $mysql = $ans.Trim('"') }
} else {
    Write-Host "Could not auto-detect MySQL." -ForegroundColor Yellow
    do { $mysql = (Read-Host "Enter the full path to mysql.exe").Trim('"') } until (Test-Path $mysql)
}

$dbName = Read-Host "Database name [my_custom_db]"
if (-not $dbName) { $dbName = 'my_custom_db' }

$appName = Read-Host "App folder name [my-app]"
if (-not $appName) { $appName = 'my-app' }

$adminEmail = Read-Host "Admin email [admin@admin.com]"
if (-not $adminEmail) { $adminEmail = 'admin@admin.com' }

$adminPass = Read-Host "Admin password [password]"
if (-not $adminPass) { $adminPass = 'password' }

function Check($step) { if ($LASTEXITCODE -ne 0) { throw "Failed at step: $step" } }

function Write-File($path, $content) {
    $full = Join-Path (Get-Location).Path $path
    $dir  = Split-Path $full -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($full, $content, (New-Object System.Text.UTF8Encoding($false)))
}

try {
    if (-not (Test-Path $mysql)) { throw "mysql.exe not found at: $mysql" }
    if ($dbName -notmatch '^\w+$') { throw "Database name may only contain letters, numbers and underscores." }

    # ---------- 0. PHP extension pre-check (maatwebsite/excel + filament need these) ----------
    $mods = php -m
    foreach ($m in 'gd', 'zip', 'intl', 'fileinfo', 'mbstring') {
        if ($mods -notcontains $m) { throw "PHP extension '$m' is missing. Enable it in E:\School\xampp\php\php.ini (remove the ';' before extension=$m), restart, and re-run." }
    }

    # ---------- 1. Laravel 10 ----------
    if (Test-Path $appName) {
        $confirm = Read-Host "Folder '$appName' already exists and will be DELETED. Continue? (y/N)"
        if ($confirm -notmatch '^[yY]') { throw "Cancelled. Nothing was changed." }
        Remove-Item -Recurse -Force $appName
    }
    composer create-project "laravel/laravel:^10.0" $appName --no-interaction --prefer-dist --no-scripts; Check 'create-project'
    Set-Location $appName
    composer config --no-interaction audit.block-insecure false
    composer install --no-interaction --prefer-dist; Check 'composer install'
    if (-not (Test-Path .env)) { Copy-Item .env.example .env }
    php artisan key:generate --ansi; Check 'key:generate'

    # ---------- 2. Filament 3 + export packages ----------
    composer require "filament/filament:3.*" -W --prefer-dist --no-interaction; Check 'filament'
    composer require "maatwebsite/excel:3.1.*" "barryvdh/laravel-dompdf:2.*" -W --prefer-dist --no-interaction; Check 'excel/pdf packages'
    php artisan filament:install --panels --no-interaction; Check 'filament:install'

    # ---------- 3. .env + database + timezone ----------
    $envLines = Get-Content .env | ForEach-Object {
        $_ -replace '^#?\s*DB_CONNECTION=.*', 'DB_CONNECTION=mysql' `
           -replace '^#?\s*DB_DATABASE=.*', "DB_DATABASE=$dbName" `
           -replace '^#?\s*DB_USERNAME=.*', 'DB_USERNAME=root' `
           -replace '^#?\s*DB_PASSWORD=.*', 'DB_PASSWORD='
    }
    if (-not ($envLines -match '^DB_DATABASE=')) { $envLines += "DB_DATABASE=$dbName" }
    $envLines | Set-Content .env
    & $mysql -u root -e "CREATE DATABASE IF NOT EXISTS $dbName;"; Check 'create database'

    $cfg = [System.IO.File]::ReadAllText((Join-Path (Get-Location).Path 'config\app.php'))
    $cfg = $cfg -replace "'timezone' => 'UTC'", "'timezone' => 'Asia/Manila'"
    Write-File 'config\app.php' $cfg

    # ---------- 4. Migrations ----------
    Write-File 'database\migrations\2026_12_04_000001_create_students_table.php' @'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        Schema::create('students', function (Blueprint $table) {
            $table->id();
            $table->string('first_name');
            $table->string('middle_name')->nullable();
            $table->string('last_name');
            $table->string('program');
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('students');
    }
};
'@

    Write-File 'database\migrations\2026_12_04_000002_create_subjects_table.php' @'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        Schema::create('subjects', function (Blueprint $table) {
            $table->id();
            $table->string('name');
            $table->string('code')->unique();
            $table->string('duration');
            $table->text('description')->nullable();
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('subjects');
    }
};
'@

    Write-File 'database\migrations\2026_12_04_000003_create_student_subject_table.php' @'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        Schema::create('student_subject', function (Blueprint $table) {
            $table->id();
            $table->foreignId('student_id')->constrained()->cascadeOnDelete();
            $table->foreignId('subject_id')->constrained()->cascadeOnDelete();
            $table->timestamps();
            $table->unique(['student_id', 'subject_id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('student_subject');
    }
};
'@

    # ---------- 5. Models ----------
    Write-File 'app\Models\Student.php' @'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsToMany;

class Student extends Model
{
    use HasFactory;

    protected $fillable = ['first_name', 'middle_name', 'last_name', 'program'];

    public function subjects(): BelongsToMany
    {
        return $this->belongsToMany(Subject::class, 'student_subject')->withTimestamps();
    }

    public function getFullNameAttribute(): string
    {
        return trim($this->first_name . ' ' . $this->middle_name . ' ' . $this->last_name);
    }
}
'@

    Write-File 'app\Models\Subject.php' @'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsToMany;

class Subject extends Model
{
    use HasFactory;

    protected $fillable = ['name', 'code', 'duration', 'description'];

    public function students(): BelongsToMany
    {
        return $this->belongsToMany(Student::class, 'student_subject')->withTimestamps();
    }
}
'@

    # ---------- 6. Export class, controller, PDF view, routes ----------
    Write-File 'app\Exports\ArrayExport.php' @'
<?php

namespace App\Exports;

use Maatwebsite\Excel\Concerns\FromArray;
use Maatwebsite\Excel\Concerns\ShouldAutoSize;
use Maatwebsite\Excel\Concerns\WithHeadings;

class ArrayExport implements FromArray, WithHeadings, ShouldAutoSize
{
    public function __construct(private array $headings, private array $rows)
    {
    }

    public function array(): array
    {
        return $this->rows;
    }

    public function headings(): array
    {
        return $this->headings;
    }
}
'@

    Write-File 'app\Http\Controllers\ExportController.php' @'
<?php

namespace App\Http\Controllers;

use App\Exports\ArrayExport;
use App\Models\Student;
use App\Models\Subject;
use Barryvdh\DomPDF\Facade\Pdf;
use Maatwebsite\Excel\Facades\Excel;

class ExportController extends Controller
{
    private function respond(string $format, string $title, array $headings, array $rows, string $file, ?string $subtitle = null)
    {
        if ($format === 'xlsx') {
            return Excel::download(new ArrayExport($headings, $rows), $file . '.xlsx');
        }

        return Pdf::loadView('pdf.report', compact('title', 'subtitle', 'headings', 'rows'))
            ->setPaper('a4', count($headings) > 4 ? 'landscape' : 'portrait')
            ->download($file . '.pdf');
    }

    // List of all students
    public function students(string $format)
    {
        $rows = Student::withCount('subjects')->orderBy('last_name')->get()
            ->map(fn ($s) => [$s->first_name, $s->middle_name ?? '', $s->last_name, $s->program, $s->subjects_count])
            ->all();

        return $this->respond($format, 'Students', ['First Name', 'Middle Name', 'Last Name', 'Program / Course', 'Subjects Enrolled'], $rows, 'students');
    }

    // List of all subjects
    public function subjects(string $format)
    {
        $rows = Subject::withCount('students')->orderBy('name')->get()
            ->map(fn ($s) => [$s->code, $s->name, $s->duration, $s->description ?? '', $s->students_count])
            ->all();

        return $this->respond($format, 'Subjects', ['Code', 'Subject Name', 'Duration', 'Description', 'Students Enrolled'], $rows, 'subjects');
    }

    // One student -> only their registered subjects
    public function student(Student $student, string $format)
    {
        $rows = $student->subjects()->orderBy('name')->get()
            ->map(fn ($s) => [$s->code, $s->name, $s->duration, $s->description ?? ''])
            ->all();

        return $this->respond(
            $format,
            'Registered Subjects',
            ['Code', 'Subject Name', 'Duration', 'Description'],
            $rows,
            'student-' . $student->id . '-subjects',
            'Student: ' . $student->full_name . ' | Program: ' . $student->program
        );
    }

    // One subject -> only its enrolled students
    public function subject(Subject $subject, string $format)
    {
        $rows = $subject->students()->orderBy('last_name')->get()
            ->map(fn ($s) => [$s->first_name, $s->middle_name ?? '', $s->last_name, $s->program])
            ->all();

        return $this->respond(
            $format,
            'Enrolled Students',
            ['First Name', 'Middle Name', 'Last Name', 'Program / Course'],
            $rows,
            'subject-' . $subject->code . '-students',
            'Subject: ' . $subject->code . ' - ' . $subject->name . ' (' . $subject->duration . ')'
        );
    }
}
'@

    Write-File 'resources\views\pdf\report.blade.php' @'
<!DOCTYPE html>
<html>
<head>
    <meta charset="utf-8">
    <title>{{ $title }}</title>
    <style>
        body { font-family: DejaVu Sans, sans-serif; font-size: 11px; color: #222; }
        h1 { font-size: 18px; margin: 0 0 4px; }
        .sub { color: #666; margin-bottom: 8px; }
        table { width: 100%; border-collapse: collapse; margin-top: 8px; }
        th { background: #f59e0b; color: #fff; text-align: left; }
        th, td { border: 1px solid #ddd; padding: 5px 6px; vertical-align: top; }
        tr:nth-child(even) td { background: #fafafa; }
    </style>
</head>
<body>
    <h1>{{ $title }}</h1>
    @if (!empty($subtitle))
        <div class="sub">{{ $subtitle }}</div>
    @endif
    <div class="sub">Generated {{ now()->format('M d, Y h:i A') }}</div>
    <table>
        <thead>
            <tr>
                @foreach ($headings as $h)
                    <th>{{ $h }}</th>
                @endforeach
            </tr>
        </thead>
        <tbody>
            @forelse ($rows as $row)
                <tr>
                    @foreach ($row as $cell)
                        <td>{{ $cell }}</td>
                    @endforeach
                </tr>
            @empty
                <tr><td colspan="{{ count($headings) }}">No records.</td></tr>
            @endforelse
        </tbody>
    </table>
</body>
</html>
'@

    $routes = @'

// ---- Exports (PDF / Excel) ----
Route::get('/login', fn () => redirect('/admin/login'))->name('login');

Route::middleware('auth')->prefix('export')->name('export.')->group(function () {
    Route::get('students/{format}', [\App\Http\Controllers\ExportController::class, 'students'])->name('students')->whereIn('format', ['pdf', 'xlsx']);
    Route::get('subjects/{format}', [\App\Http\Controllers\ExportController::class, 'subjects'])->name('subjects')->whereIn('format', ['pdf', 'xlsx']);
    Route::get('students/{student}/{format}', [\App\Http\Controllers\ExportController::class, 'student'])->name('student')->whereIn('format', ['pdf', 'xlsx']);
    Route::get('subjects/{subject}/{format}', [\App\Http\Controllers\ExportController::class, 'subject'])->name('subject')->whereIn('format', ['pdf', 'xlsx']);
});
'@
    [System.IO.File]::AppendAllText((Join-Path (Get-Location).Path 'routes\web.php'), $routes, (New-Object System.Text.UTF8Encoding($false)))

    # ---------- 7. Filament: Student resource ----------
    Write-File 'app\Filament\Resources\StudentResource.php' @'
<?php

namespace App\Filament\Resources;

use App\Filament\Resources\StudentResource\Pages;
use App\Filament\Resources\StudentResource\RelationManagers;
use App\Models\Student;
use Filament\Forms;
use Filament\Forms\Form;
use Filament\Resources\Resource;
use Filament\Tables;
use Filament\Tables\Table;

class StudentResource extends Resource
{
    protected static ?string $model = Student::class;

    protected static ?string $navigationIcon = 'heroicon-o-academic-cap';

    public static function form(Form $form): Form
    {
        return $form->schema([
            Forms\Components\TextInput::make('first_name')->required()->maxLength(255),
            Forms\Components\TextInput::make('middle_name')->maxLength(255),
            Forms\Components\TextInput::make('last_name')->required()->maxLength(255),
            Forms\Components\TextInput::make('program')->label('Program / Course')->required()->maxLength(255),
        ]);
    }

    public static function table(Table $table): Table
    {
        return $table
            ->columns([
                Tables\Columns\TextColumn::make('first_name')->searchable()->sortable(),
                Tables\Columns\TextColumn::make('middle_name')->searchable(),
                Tables\Columns\TextColumn::make('last_name')->searchable()->sortable(),
                Tables\Columns\TextColumn::make('program')->label('Program / Course')->searchable()->sortable(),
                Tables\Columns\TextColumn::make('subjects_count')->counts('subjects')->label('Subjects')->badge()->sortable(),
            ])
            ->headerActions([
                Tables\Actions\Action::make('pdf')
                    ->label('Print to PDF')
                    ->icon('heroicon-o-printer')
                    ->color('gray')
                    ->url(fn () => route('export.students', ['format' => 'pdf']))
                    ->openUrlInNewTab(),
                Tables\Actions\Action::make('excel')
                    ->label('Export to Excel')
                    ->icon('heroicon-o-table-cells')
                    ->color('success')
                    ->url(fn () => route('export.students', ['format' => 'xlsx'])),
            ])
            ->actions([
                Tables\Actions\ViewAction::make(),
                Tables\Actions\EditAction::make(),
                Tables\Actions\DeleteAction::make(),
            ])
            ->bulkActions([
                Tables\Actions\BulkActionGroup::make([
                    Tables\Actions\DeleteBulkAction::make(),
                ]),
            ]);
    }

    public static function getRelations(): array
    {
        return [
            RelationManagers\SubjectsRelationManager::class,
        ];
    }

    public static function getPages(): array
    {
        return [
            'index'  => Pages\ListStudents::route('/'),
            'create' => Pages\CreateStudent::route('/create'),
            'view'   => Pages\ViewStudent::route('/{record}'),
            'edit'   => Pages\EditStudent::route('/{record}/edit'),
        ];
    }
}
'@

    Write-File 'app\Filament\Resources\StudentResource\Pages\ListStudents.php' @'
<?php

namespace App\Filament\Resources\StudentResource\Pages;

use App\Filament\Resources\StudentResource;
use Filament\Actions;
use Filament\Resources\Pages\ListRecords;

class ListStudents extends ListRecords
{
    protected static string $resource = StudentResource::class;

    protected function getHeaderActions(): array
    {
        return [Actions\CreateAction::make()];
    }
}
'@

    Write-File 'app\Filament\Resources\StudentResource\Pages\CreateStudent.php' @'
<?php

namespace App\Filament\Resources\StudentResource\Pages;

use App\Filament\Resources\StudentResource;
use Filament\Resources\Pages\CreateRecord;

class CreateStudent extends CreateRecord
{
    protected static string $resource = StudentResource::class;
}
'@

    Write-File 'app\Filament\Resources\StudentResource\Pages\EditStudent.php' @'
<?php

namespace App\Filament\Resources\StudentResource\Pages;

use App\Filament\Resources\StudentResource;
use Filament\Actions;
use Filament\Resources\Pages\EditRecord;

class EditStudent extends EditRecord
{
    protected static string $resource = StudentResource::class;

    protected function getHeaderActions(): array
    {
        return [
            Actions\ViewAction::make(),
            Actions\DeleteAction::make(),
        ];
    }
}
'@

    Write-File 'app\Filament\Resources\StudentResource\Pages\ViewStudent.php' @'
<?php

namespace App\Filament\Resources\StudentResource\Pages;

use App\Filament\Resources\StudentResource;
use Filament\Actions;
use Filament\Resources\Pages\ViewRecord;

class ViewStudent extends ViewRecord
{
    protected static string $resource = StudentResource::class;

    protected function getHeaderActions(): array
    {
        return [
            Actions\EditAction::make(),
            Actions\Action::make('pdf')
                ->label('Print to PDF')
                ->icon('heroicon-o-printer')
                ->color('gray')
                ->url(fn () => route('export.student', ['student' => $this->record, 'format' => 'pdf']))
                ->openUrlInNewTab(),
            Actions\Action::make('excel')
                ->label('Export to Excel')
                ->icon('heroicon-o-table-cells')
                ->color('success')
                ->url(fn () => route('export.student', ['student' => $this->record, 'format' => 'xlsx'])),
        ];
    }
}
'@

    Write-File 'app\Filament\Resources\StudentResource\RelationManagers\SubjectsRelationManager.php' @'
<?php

namespace App\Filament\Resources\StudentResource\RelationManagers;

use Filament\Resources\RelationManagers\RelationManager;
use Filament\Tables;
use Filament\Tables\Table;

class SubjectsRelationManager extends RelationManager
{
    protected static string $relationship = 'subjects';

    protected static ?string $title = 'Registered Subjects';

    // allow attach/detach on the View page too
    public function isReadOnly(): bool
    {
        return false;
    }

    public function table(Table $table): Table
    {
        return $table
            ->recordTitleAttribute('name')
            ->columns([
                Tables\Columns\TextColumn::make('code')->searchable()->sortable(),
                Tables\Columns\TextColumn::make('name')->label('Subject Name')->searchable()->sortable(),
                Tables\Columns\TextColumn::make('duration'),
                Tables\Columns\TextColumn::make('description')->limit(50),
            ])
            ->headerActions([
                Tables\Actions\AttachAction::make()
                    ->label('Attach subject')
                    ->preloadRecordSelect()
                    ->multiple()
                    ->recordSelectSearchColumns(['name', 'code']),
            ])
            ->actions([
                Tables\Actions\DetachAction::make(),
            ])
            ->bulkActions([
                Tables\Actions\BulkActionGroup::make([
                    Tables\Actions\DetachBulkAction::make(),
                ]),
            ]);
    }
}
'@

    # ---------- 8. Filament: Subject resource ----------
    Write-File 'app\Filament\Resources\SubjectResource.php' @'
<?php

namespace App\Filament\Resources;

use App\Filament\Resources\SubjectResource\Pages;
use App\Filament\Resources\SubjectResource\RelationManagers;
use App\Models\Subject;
use Filament\Forms;
use Filament\Forms\Form;
use Filament\Resources\Resource;
use Filament\Tables;
use Filament\Tables\Table;

class SubjectResource extends Resource
{
    protected static ?string $model = Subject::class;

    protected static ?string $navigationIcon = 'heroicon-o-book-open';

    public static function form(Form $form): Form
    {
        return $form->schema([
            Forms\Components\TextInput::make('name')->label('Subject Name')->required()->maxLength(255),
            Forms\Components\TextInput::make('code')->label('Subject Code')->required()->maxLength(50)->unique(ignoreRecord: true),
            Forms\Components\TextInput::make('duration')->required()->maxLength(255)->placeholder('e.g. 1 semester / 54 hours'),
            Forms\Components\Textarea::make('description')->rows(4)->columnSpanFull(),
        ]);
    }

    public static function table(Table $table): Table
    {
        return $table
            ->columns([
                Tables\Columns\TextColumn::make('code')->searchable()->sortable(),
                Tables\Columns\TextColumn::make('name')->label('Subject Name')->searchable()->sortable(),
                Tables\Columns\TextColumn::make('duration')->sortable(),
                Tables\Columns\TextColumn::make('description')->limit(40),
                Tables\Columns\TextColumn::make('students_count')->counts('students')->label('Students')->badge()->sortable(),
            ])
            ->headerActions([
                Tables\Actions\Action::make('pdf')
                    ->label('Print to PDF')
                    ->icon('heroicon-o-printer')
                    ->color('gray')
                    ->url(fn () => route('export.subjects', ['format' => 'pdf']))
                    ->openUrlInNewTab(),
                Tables\Actions\Action::make('excel')
                    ->label('Export to Excel')
                    ->icon('heroicon-o-table-cells')
                    ->color('success')
                    ->url(fn () => route('export.subjects', ['format' => 'xlsx'])),
            ])
            ->actions([
                Tables\Actions\ViewAction::make(),
                Tables\Actions\EditAction::make(),
                Tables\Actions\DeleteAction::make(),
            ])
            ->bulkActions([
                Tables\Actions\BulkActionGroup::make([
                    Tables\Actions\DeleteBulkAction::make(),
                ]),
            ]);
    }

    public static function getRelations(): array
    {
        return [
            RelationManagers\StudentsRelationManager::class,
        ];
    }

    public static function getPages(): array
    {
        return [
            'index'  => Pages\ListSubjects::route('/'),
            'create' => Pages\CreateSubject::route('/create'),
            'view'   => Pages\ViewSubject::route('/{record}'),
            'edit'   => Pages\EditSubject::route('/{record}/edit'),
        ];
    }
}
'@

    Write-File 'app\Filament\Resources\SubjectResource\Pages\ListSubjects.php' @'
<?php

namespace App\Filament\Resources\SubjectResource\Pages;

use App\Filament\Resources\SubjectResource;
use Filament\Actions;
use Filament\Resources\Pages\ListRecords;

class ListSubjects extends ListRecords
{
    protected static string $resource = SubjectResource::class;

    protected function getHeaderActions(): array
    {
        return [Actions\CreateAction::make()];
    }
}
'@

    Write-File 'app\Filament\Resources\SubjectResource\Pages\CreateSubject.php' @'
<?php

namespace App\Filament\Resources\SubjectResource\Pages;

use App\Filament\Resources\SubjectResource;
use Filament\Resources\Pages\CreateRecord;

class CreateSubject extends CreateRecord
{
    protected static string $resource = SubjectResource::class;
}
'@

    Write-File 'app\Filament\Resources\SubjectResource\Pages\EditSubject.php' @'
<?php

namespace App\Filament\Resources\SubjectResource\Pages;

use App\Filament\Resources\SubjectResource;
use Filament\Actions;
use Filament\Resources\Pages\EditRecord;

class EditSubject extends EditRecord
{
    protected static string $resource = SubjectResource::class;

    protected function getHeaderActions(): array
    {
        return [
            Actions\ViewAction::make(),
            Actions\DeleteAction::make(),
        ];
    }
}
'@

    Write-File 'app\Filament\Resources\SubjectResource\Pages\ViewSubject.php' @'
<?php

namespace App\Filament\Resources\SubjectResource\Pages;

use App\Filament\Resources\SubjectResource;
use Filament\Actions;
use Filament\Resources\Pages\ViewRecord;

class ViewSubject extends ViewRecord
{
    protected static string $resource = SubjectResource::class;

    protected function getHeaderActions(): array
    {
        return [
            Actions\EditAction::make(),
            Actions\Action::make('pdf')
                ->label('Print to PDF')
                ->icon('heroicon-o-printer')
                ->color('gray')
                ->url(fn () => route('export.subject', ['subject' => $this->record, 'format' => 'pdf']))
                ->openUrlInNewTab(),
            Actions\Action::make('excel')
                ->label('Export to Excel')
                ->icon('heroicon-o-table-cells')
                ->color('success')
                ->url(fn () => route('export.subject', ['subject' => $this->record, 'format' => 'xlsx'])),
        ];
    }
}
'@

    Write-File 'app\Filament\Resources\SubjectResource\RelationManagers\StudentsRelationManager.php' @'
<?php

namespace App\Filament\Resources\SubjectResource\RelationManagers;

use Filament\Resources\RelationManagers\RelationManager;
use Filament\Tables;
use Filament\Tables\Table;

class StudentsRelationManager extends RelationManager
{
    protected static string $relationship = 'students';

    protected static ?string $title = 'Enrolled Students';

    public function isReadOnly(): bool
    {
        return false;
    }

    public function table(Table $table): Table
    {
        return $table
            ->recordTitleAttribute('first_name')
            ->recordTitle(fn ($record) => $record->full_name)
            ->columns([
                Tables\Columns\TextColumn::make('first_name')->searchable()->sortable(),
                Tables\Columns\TextColumn::make('middle_name')->searchable(),
                Tables\Columns\TextColumn::make('last_name')->searchable()->sortable(),
                Tables\Columns\TextColumn::make('program')->label('Program / Course'),
            ])
            ->headerActions([
                Tables\Actions\AttachAction::make()
                    ->label('Attach student')
                    ->preloadRecordSelect()
                    ->multiple()
                    ->recordSelectSearchColumns(['first_name', 'middle_name', 'last_name']),
            ])
            ->actions([
                Tables\Actions\DetachAction::make(),
            ])
            ->bulkActions([
                Tables\Actions\BulkActionGroup::make([
                    Tables\Actions\DetachBulkAction::make(),
                ]),
            ]);
    }
}
'@

    # ---------- 9. Dashboard widgets ----------
    Write-File 'app\Filament\Widgets\SubjectEnrollmentChart.php' @'
<?php

namespace App\Filament\Widgets;

use App\Models\Subject;
use Filament\Widgets\ChartWidget;

class SubjectEnrollmentChart extends ChartWidget
{
    protected static ?string $heading = 'Students enrolled per subject';

    protected static ?int $sort = 2;

    protected int|string|array $columnSpan = 'full';

    protected function getType(): string
    {
        return 'bar';
    }

    protected function getData(): array
    {
        $subjects = Subject::withCount('students')->orderBy('name')->get();

        return [
            'datasets' => [
                [
                    'label' => 'Enrolled students',
                    'data' => $subjects->pluck('students_count')->all(),
                    'backgroundColor' => '#f59e0b',
                ],
            ],
            'labels' => $subjects->map(fn ($s) => $s->code . ' - ' . $s->name)->all(),
        ];
    }

    protected function getOptions(): array
    {
        return [
            'plugins' => ['legend' => ['display' => false]],
            'scales' => ['y' => ['beginAtZero' => true, 'ticks' => ['precision' => 0]]],
        ];
    }
}
'@

    Write-File 'app\Filament\Widgets\EnrollmentStatusChart.php' @'
<?php

namespace App\Filament\Widgets;

use App\Models\Student;
use Filament\Widgets\ChartWidget;

class EnrollmentStatusChart extends ChartWidget
{
    protected static ?string $heading = 'Students taking classes vs. no subjects';

    protected static ?int $sort = 3;

    protected static ?string $maxHeight = '300px';

    protected function getType(): string
    {
        return 'pie';
    }

    protected function getData(): array
    {
        return [
            'datasets' => [
                [
                    'data' => [
                        Student::has('subjects')->count(),
                        Student::doesntHave('subjects')->count(),
                    ],
                    'backgroundColor' => ['#10b981', '#f59e0b'],
                ],
            ],
            'labels' => ['Enrolled (1+ subjects)', 'Not enrolled (0 subjects)'],
        ];
    }

    protected function getOptions(): array
    {
        return [
            'scales' => [
                'x' => ['display' => false],
                'y' => ['display' => false],
            ],
        ];
    }
}
'@

    # ---------- 10. Migrate, admin user, clear caches, serve ----------
    php artisan migrate --no-interaction; Check 'migrate'
    php artisan make:filament-user --name="Admin" --email="$adminEmail" --password="$adminPass"; Check 'make:filament-user'
    php artisan optimize:clear | Out-Null

    Write-Host "`nDone. Open http://127.0.0.1:8000/admin  ($adminEmail / $adminPass)`n" -ForegroundColor Green
    php artisan serve
}
catch {
    Write-Host "`nERROR: $_" -ForegroundColor Red
    return
}
