# ============================================================
# Laravel 10 + Filament 3 : flexible panel generator (many-to-many)
# Run with:  powershell -ExecutionPolicy Bypass -File .\flexible-setup.ps1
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

# ---------- Panel generator (PHP) ----------
$generator = @'
<?php
// Usage:  php gen.php ask spec.json   (questions)
//         php gen.php build spec.json (run inside the Laravel folder)

const TYPES = ['text', 'textarea', 'number', 'decimal', 'date', 'yesno', 'email', 'select'];

function out(string $s = ''): void { echo $s . PHP_EOL; }

function ask(string $q, string $default = ''): string
{
    echo $q . ($default !== '' ? " [$default]" : '') . ': ';
    $line = fgets(STDIN);
    if ($line === false) { fwrite(STDERR, "\nInput closed. Cancelled.\n"); exit(1); }
    $line = trim($line);
    return $line === '' ? $default : $line;
}

function yes(string $q, bool $default = false): bool
{
    $a = strtolower(ask($q . ($default ? ' (Y/n)' : ' (y/N)')));
    return $a === '' ? $default : $a[0] === 'y';
}

function number(string $q, int $min, int $max, string $default = ''): int
{
    while (true) {
        $a = ask($q, $default);
        if (ctype_digit($a) && $a >= $min && $a <= $max) return (int) $a;
        out("  Please type a number from $min to $max.");
    }
}

function snake(string $s): string
{
    $s = preg_replace('/([a-z])([A-Z])/', '$1_$2', trim($s));
    return trim(preg_replace('/[^a-z0-9]+/', '_', strtolower($s)), '_');
}
function studly(string $s): string { return str_replace(' ', '', ucwords(str_replace('_', ' ', $s))); }
function words(string $s): string { return ucwords(str_replace('_', ' ', $s)); }
function validName(string $s, int $max): bool
{
    // every word must start with a letter
    return strlen($s) <= $max && preg_match('/^[a-z][a-z0-9]*(_[a-z][a-z0-9]*)*$/', $s) === 1;
}
function plural(string $w): string
{
    if (preg_match('/[^aeiou]y$/i', $w)) return substr($w, 0, -1) . 'ies';
    if (preg_match('/(s|x|z|ch|sh)$/i', $w)) return $w . 'es';
    return $w . 's';
}

function askField(int $n, array $used): array
{
    out("  Field #$n");
    $reserved = ['id', 'created_at', 'updated_at', 'display_name', 'exists', 'incrementing', 'timestamps'];
    while (true) {
        $label = ask('    Field name (e.g. First Name)');
        $name = snake($label);
        if (!validName($name, 40)) out('    Use letters/numbers; each word must start with a letter (max 40).');
        elseif (in_array($name, $reserved, true) || isset($used[$name])) out('    That name is reserved or already used.');
        else break;
    }
    out('    Types: 1=text 2=long text 3=whole number 4=decimal 5=date 6=yes/no 7=email 8=dropdown');
    $type = TYPES[number('    Type', 1, 8, '1') - 1];
    $f = ['name' => $name, 'label' => preg_match('/[A-Z]/', $label) ? $label : words($name), 'type' => $type,
          'required' => false, 'unique' => false, 'options' => []];
    if ($type === 'select') {
        do {
            $f['options'] = array_values(array_unique(array_filter(array_map('trim', explode(',', ask('    Choices, separated by commas'))), 'strlen')));
        } while (!$f['options']);
    }
    if ($type !== 'yesno') $f['required'] = yes('    Required?', true);
    if (in_array($type, ['text', 'number', 'email'], true)) $f['unique'] = yes('    Must be unique?');
    return $f;
}

function askSpec(): array
{
    out();
    out('=== Build your panels (sidebar menus) ===');
    $count = number('How many panels?', 1, 15, '2');
    $panels = [];
    $badClass = ['user', 'class', 'resource', 'model', 'form', 'forms', 'table', 'tables', 'page', 'pages', 'action', 'actions',
        'list', 'array', 'function', 'return', 'new', 'public', 'private', 'static', 'default', 'switch', 'case', 'echo', 'print',
        'abstract', 'interface', 'trait', 'enum', 'parent', 'self', 'object', 'string', 'int', 'float', 'bool', 'true', 'false',
        'null', 'match', 'fn', 'for', 'foreach', 'if', 'else', 'while', 'do', 'use', 'namespace', 'const', 'var', 'global', 'include',
        'require', 'empty', 'isset', 'unset', 'eval', 'exit', 'die', 'try', 'catch', 'throw', 'final', 'finally', 'clone', 'goto',
        'extends', 'implements', 'instanceof', 'insteadof', 'yield', 'readonly', 'iterable', 'mixed', 'never', 'void', 'callable',
        'declare', 'continue', 'break', 'and', 'or', 'xor', 'protected', 'has_factory', 'belongs_to_many', 'attribute', 'relation', 'touch'];
    $badTable = ['users', 'migrations', 'failed_jobs', 'password_reset_tokens', 'personal_access_tokens'];

    for ($i = 1; $i <= $count; $i++) {
        out();
        out("--- Panel $i of $count ---");
        while (true) {
            $one = snake(ask('Panel name, SINGULAR (e.g. Student)'));
            if (!validName($one, 25) || in_array($one, $badClass, true)) { out('  Invalid or reserved name (for "Class" try "Classroom"; for "User" try "Member").'); continue; }
            $many = snake(ask('Plural name', words(plural($one))));
            if (!validName($many, 30) || in_array($many, $badTable, true)) { out('  Invalid or reserved plural.'); continue; }
            $clash = false;
            foreach ($panels as $p) if ($p['one'] === $one || $p['many'] === $many) $clash = true;
            if ($clash) { out('  You already have a panel with that name.'); continue; }
            break;
        }
        $n = number('How many fields to fill up in ' . words($one) . '?', 1, 30);
        $fields = [];
        for ($j = 1; $j <= $n; $j++) {
            $f = askField($j, $fields);
            $fields[$f['name']] = $f;
        }
        $fields = array_values($fields);
        $usable = array_values(array_filter($fields, fn ($f) => !in_array($f['type'], ['textarea', 'date', 'yesno'], true)));
        $title = [];
        if ($usable) {
            out('  Which field(s) identify one record? (used in dropdowns, charts, reports)');
            foreach ($usable as $k => $f) out('    ' . ($k + 1) . '. ' . $f['label']);
            while (!$title) {
                foreach (explode(',', ask('  Numbers, e.g. 1 or 1,2,3', '1')) as $x) {
                    $x = (int) trim($x);
                    if (isset($usable[$x - 1])) $title[] = $usable[$x - 1]['name'];
                }
                $title = array_values(array_unique($title));
            }
        }
        $panels[] = ['one' => $one, 'many' => $many, 'fields' => $fields, 'title' => $title];
    }

    $links = [];
    if ($count > 1) {
        out();
        out('=== Relationships (many-to-many, with Attach / Detach) ===');
        for ($a = 0; $a < $count; $a++) {
            for ($b = $a + 1; $b < $count; $b++) {
                $A = $panels[$a]; $B = $panels[$b];
                if (!yes('Connect ' . words($A['many']) . ' <-> ' . words($B['many']) . '?', $count === 2)) continue;
                $pair = [$A['one'], $B['one']];
                sort($pair);
                $pivot = implode('_', $pair);
                $names = fn ($p) => array_column($p['fields'], 'name');
                $bad = array_intersect($names($A), [$B['many'], $B['many'] . '_count'])
                    || array_intersect($names($B), [$A['many'], $A['many'] . '_count'])
                    || in_array($pivot, array_column($panels, 'many'), true)
                    || in_array($pivot, array_column($links, 'pivot'), true);
                if ($bad) { out('  Skipped: a field or panel name clashes with this connection.'); continue; }
                $links[] = ['a' => $a, 'b' => $b, 'pivot' => $pivot,
                    'titleInA' => ask('  List title shown inside a ' . words($A['one']), words($B['many'])),
                    'titleInB' => ask('  List title shown inside a ' . words($B['one']), words($A['many']))];
            }
        }
    }
    $charts = false;
    if ($links) {
        out();
        out('=== Dashboard ===');
        $charts = yes('Show graphs (bar and pie charts) on the dashboard?', true);
    }
    return ['panels' => $panels, 'links' => $links, 'charts' => $charts];
}

// ------------------------------------------------------------ build

function q($v): string { return var_export($v, true); }

function put(string $path, string $content): void
{
    $dir = dirname($path);
    if (!is_dir($dir)) mkdir($dir, 0777, true);
    file_put_contents($path, $content);
}

function fill(string $tpl, array $vars): string { return strtr($tpl, $vars) . "\n"; }

// relations of panel $i: list of [other panel index, tab title]
function relationsOf(array $spec, int $i): array
{
    $r = [];
    foreach ($spec['links'] as $l) {
        if ($l['a'] === $i) $r[] = ['other' => $l['b'], 'pivot' => $l['pivot'], 'title' => $l['titleInA']];
        if ($l['b'] === $i) $r[] = ['other' => $l['a'], 'pivot' => $l['pivot'], 'title' => $l['titleInB']];
    }
    return $r;
}

function columns(array $p): string
{
    $out = [];
    foreach ($p['fields'] as $f) {
        $n = q($f['name']); $l = q($f['label']);
        $out[] = match ($f['type']) {
            'yesno' => "Tables\\Columns\\IconColumn::make($n)->label($l)->boolean()->sortable(),",
            'textarea' => "Tables\\Columns\\TextColumn::make($n)->label($l)->limit(40)->searchable(),",
            'date' => "Tables\\Columns\\TextColumn::make($n)->label($l)->date()->sortable(),",
            default => "Tables\\Columns\\TextColumn::make($n)->label($l)->searchable()->sortable(),",
        };
    }
    return implode("\n                ", $out);
}

function formFields(array $p): string
{
    $out = [];
    foreach ($p['fields'] as $f) {
        $n = q($f['name']);
        $c = match ($f['type']) {
            'textarea' => "Forms\\Components\\Textarea::make($n)->rows(4)->columnSpanFull()",
            'number' => "Forms\\Components\\TextInput::make($n)->numeric()->integer()",
            'decimal' => "Forms\\Components\\TextInput::make($n)->numeric()",
            'date' => "Forms\\Components\\DatePicker::make($n)",
            'yesno' => "Forms\\Components\\Toggle::make($n)",
            'email' => "Forms\\Components\\TextInput::make($n)->email()->maxLength(255)",
            'select' => "Forms\\Components\\Select::make($n)->options(" . str_replace("\n", ' ', q(array_combine($f['options'], $f['options']))) . ')',
            default => "Forms\\Components\\TextInput::make($n)->maxLength(255)",
        };
        $c .= '->label(' . q($f['label']) . ')';
        if ($f['required']) $c .= '->required()';
        if ($f['unique']) $c .= '->unique(ignoreRecord: true)';
        $out[] = $c . ',';
    }
    return implode("\n            ", $out);
}

function migration(string $table, array $lines): string
{
    return fill(<<<'PHP'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        Schema::create('__T__', function (Blueprint $table) {
            __L__
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('__T__');
    }
};
PHP, ['__T__' => $table, '__L__' => implode("\n            ", $lines)]);
}

function build(array $spec): void
{
    $P = $spec['panels'];
    $seq = 0;
    $mig = function (string $table, array $lines) use (&$seq) {
        put(sprintf('database/migrations/2026_12_05_%06d_create_%s_table.php', ++$seq, $table), migration($table, $lines));
    };

    foreach ($P as $p) {
        $lines = ['$table->id();'];
        foreach ($p['fields'] as $f) {
            $method = ['text' => 'string', 'textarea' => 'text', 'number' => 'bigInteger', 'decimal' => 'decimal',
                       'date' => 'date', 'yesno' => 'boolean', 'email' => 'string', 'select' => 'string'][$f['type']];
            $c = "\$table->$method(" . q($f['name']) . ($f['type'] === 'decimal' ? ', 12, 2' : '') . ')';
            if ($f['type'] === 'yesno') $c .= '->default(false)';
            elseif (!$f['required']) $c .= '->nullable()';
            if ($f['unique']) $c .= '->unique(' . q('u_' . $f['name']) . ')';
            $lines[] = $c . ';';
        }
        $lines[] = '$table->timestamps();';
        $mig($p['many'], $lines);
    }

    foreach ($spec['links'] as $k => $l) {
        $A = $P[$l['a']]; $B = $P[$l['b']];
        $lines = ['$table->id();'];
        foreach ([[$A, 'a'], [$B, 'b']] as [$x, $s]) {
            $lines[] = "\$table->unsignedBigInteger('{$x['one']}_id');";
            $lines[] = "\$table->foreign('{$x['one']}_id', 'link{$k}_{$s}_fk')->references('id')->on('{$x['many']}')->cascadeOnDelete();";
        }
        $lines[] = '$table->timestamps();';
        $lines[] = "\$table->unique(['{$A['one']}_id', '{$B['one']}_id'], 'link{$k}_unique');";
        $mig($l['pivot'], $lines);
    }

    $config = [];
    foreach ($P as $i => $p) {
        $Model = studly($p['one']);
        $Many = studly($p['many']);
        $rels = relationsOf($spec, $i);

        // ---- model
        $methods = '';
        foreach ($rels as $r) {
            $o = $P[$r['other']];
            $methods .= fill(<<<'PHP'

    public function __METHOD__(): BelongsToMany
    {
        return $this->belongsToMany(__OTHER__::class, '__PIVOT__', '__MINE___id', '__THEIRS___id')->withTimestamps();
    }
PHP, ['__METHOD__' => lcfirst(studly($o['many'])), '__OTHER__' => studly($o['one']), '__PIVOT__' => $r['pivot'], '__MINE__' => $p['one'], '__THEIRS__' => $o['one']]);
        }
        $casts = [];
        foreach ($p['fields'] as $f) {
            if ($f['type'] === 'date') $casts[$f['name']] = 'date';
            if ($f['type'] === 'yesno') $casts[$f['name']] = 'boolean';
        }
        $parts = implode(', ', array_map(fn ($t) => "\$this->$t", $p['title']));
        put("app/Models/$Model.php", fill(<<<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsToMany;

class __MODEL__ extends Model
{
    use HasFactory;

    protected $table = '__TABLE__';

    protected $fillable = [__FILLABLE__];

    protected $casts = __CASTS__;

    public function getDisplayNameAttribute(): string
    {
        $name = implode(' ', array_filter([__PARTS__], fn ($v) => filled($v)));

        return $name !== '' ? $name : '__LABEL__ #' . $this->id;
    }
__METHODS__}
PHP, ['__MODEL__' => $Model, '__TABLE__' => $p['many'], '__FILLABLE__' => implode(', ', array_map(fn ($f) => q($f['name']), $p['fields'])),
      '__CASTS__' => str_replace("\n", ' ', q($casts)), '__PARTS__' => $parts, '__LABEL__' => words($p['one']), '__METHODS__' => $methods]));

        // ---- resource
        $counts = '';
        $managers = [];
        foreach ($rels as $r) {
            $o = $P[$r['other']];
            $counts .= "\n                Tables\\Columns\\TextColumn::make('{$o['many']}_count')->counts('" . lcfirst(studly($o['many'])) . "')->label(" . q(words($o['many'])) . ")->badge()->sortable(),";
            $managers[] = 'RelationManagers\\' . studly($o['many']) . 'RelationManager::class,';
        }
        $base = "app/Filament/Resources/{$Model}Resource";
        $common = ['__MODEL__' => $Model, '__MANY__' => $Many, '__KEY__' => $p['many']];
        put("$base.php", fill(<<<'PHP'
<?php

namespace App\Filament\Resources;

use App\Filament\Resources\__MODEL__Resource\Pages;
use App\Filament\Resources\__MODEL__Resource\RelationManagers;
use App\Models\__MODEL__;
use Filament\Forms;
use Filament\Forms\Form;
use Filament\Resources\Resource;
use Filament\Tables;
use Filament\Tables\Table;

class __MODEL__Resource extends Resource
{
    protected static ?string $model = __MODEL__::class;

    protected static ?string $navigationIcon = 'heroicon-o-rectangle-stack';

    protected static ?int $navigationSort = __SORT__;

    protected static ?string $slug = '__SLUG__';

    protected static ?string $modelLabel = '__ONELABEL__';

    protected static ?string $pluralModelLabel = '__MANYLABEL__';

    protected static ?string $navigationLabel = '__MANYLABEL__';

    public static function form(Form $form): Form
    {
        return $form->schema([
            __FORM__
        ]);
    }

    public static function table(Table $table): Table
    {
        return $table
            ->columns([
                __COLUMNS____COUNTS__
            ])
            ->headerActions([
                Tables\Actions\Action::make('pdf')
                    ->label('Print to PDF')
                    ->icon('heroicon-o-printer')
                    ->color('gray')
                    ->url(fn () => route('export.list', ['panel' => '__KEY__', 'format' => 'pdf']))
                    ->openUrlInNewTab(),
                Tables\Actions\Action::make('excel')
                    ->label('Export to Excel')
                    ->icon('heroicon-o-table-cells')
                    ->color('success')
                    ->url(fn () => route('export.list', ['panel' => '__KEY__', 'format' => 'xlsx'])),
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
            __MANAGERS__
        ];
    }

    public static function getPages(): array
    {
        return [
            'index'  => Pages\List__MANY__::route('/'),
            'create' => Pages\Create__MODEL__::route('/create'),
            'view'   => Pages\View__MODEL__::route('/{record}'),
            'edit'   => Pages\Edit__MODEL__::route('/{record}/edit'),
        ];
    }
}
PHP, $common + ['__SORT__' => (string) ($i + 1), '__SLUG__' => str_replace('_', '-', $p['many']), '__ONELABEL__' => words($p['one']),
      '__MANYLABEL__' => words($p['many']), '__FORM__' => formFields($p), '__COLUMNS__' => columns($p), '__COUNTS__' => $counts,
      '__MANAGERS__' => implode("\n            ", $managers)]));

        // ---- pages
        $page = function (string $class, string $parent, string $body) use ($base, $Model) {
            put("$base/Pages/$class.php", fill(<<<'PHP'
<?php

namespace App\Filament\Resources\__MODEL__Resource\Pages;

use App\Filament\Resources\__MODEL__Resource;
use Filament\Actions;
use Filament\Resources\Pages\__PARENT__;

class __CLASS__ extends __PARENT__
{
    protected static string $resource = __MODEL__Resource::class;
__BODY__}
PHP, ['__MODEL__' => $Model, '__CLASS__' => $class, '__PARENT__' => $parent, '__BODY__' => $body]));
        };
        $header = fn (string $items) => "\n    protected function getHeaderActions(): array\n    {\n        return [\n$items        ];\n    }\n";
        $page("List$Many", 'ListRecords', $header("            Actions\\CreateAction::make(),\n"));
        $page("Create$Model", 'CreateRecord', '');
        $page("Edit$Model", 'EditRecord', $header("            Actions\\ViewAction::make(),\n            Actions\\DeleteAction::make(),\n"));

        // view page: one PDF + Excel pair per connection (or the record itself if none)
        $targets = $rels ? array_map(fn ($r) => [$P[$r['other']]['many'], count($rels) > 1 ? $r['title'] . ': ' : ''], $rels) : [['details', '']];
        $buttons = "            Actions\\EditAction::make(),\n";
        foreach ($targets as [$t, $prefix]) {
            foreach (['pdf' => ['Print to PDF', 'heroicon-o-printer', 'gray'], 'xlsx' => ['Export to Excel', 'heroicon-o-table-cells', 'success']] as $fmt => [$label, $icon, $color]) {
                $buttons .= "            Actions\\Action::make('{$fmt}_{$t}')\n"
                    . '                ->label(' . q($prefix . $label) . ")\n"
                    . "                ->icon('$icon')\n"
                    . "                ->color('$color')\n"
                    . "                ->url(fn () => route('export.record', ['panel' => '{$p['many']}', 'id' => \$this->record->getKey(), 'target' => '$t', 'format' => '$fmt']))"
                    . ($fmt === 'pdf' ? "\n                ->openUrlInNewTab()" : '') . ",\n";
            }
        }
        $page("View$Model", 'ViewRecord', $header($buttons));

        // ---- relation managers
        foreach ($rels as $r) {
            $o = $P[$r['other']];
            $class = studly($o['many']) . 'RelationManager';
            $search = $o['title'] ?: ['id'];
            put("$base/RelationManagers/$class.php", fill(<<<'PHP'
<?php

namespace App\Filament\Resources\__MODEL__Resource\RelationManagers;

use Filament\Resources\RelationManagers\RelationManager;
use Filament\Tables;
use Filament\Tables\Table;

class __CLASS__ extends RelationManager
{
    protected static string $relationship = '__REL__';

    protected static ?string $title = __TITLE__;

    // allow attach/detach on the View page too
    public function isReadOnly(): bool
    {
        return false;
    }

    public function table(Table $table): Table
    {
        return $table
            ->recordTitleAttribute('__FIRST__')
            ->recordTitle(fn ($record) => $record->display_name)
            ->columns([
                __COLUMNS__
            ])
            ->headerActions([
                Tables\Actions\AttachAction::make()
                    ->label(__ATTACH__)
                    ->preloadRecordSelect()
                    ->multiple()
                    ->recordSelectSearchColumns([__SEARCH__]),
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
PHP, ['__MODEL__' => $Model, '__CLASS__' => $class, '__REL__' => lcfirst(studly($o['many'])), '__TITLE__' => q($r['title']),
      '__FIRST__' => $search[0], '__COLUMNS__' => columns($o), '__ATTACH__' => q('Attach ' . strtolower(words($o['one']))),
      '__SEARCH__' => implode(', ', array_map('q', $search))]));
        }

        // ---- export config
        $relCfg = [];
        foreach ($rels as $r) $relCfg[$P[$r['other']]['many']] = ['method' => lcfirst(studly($P[$r['other']]['many'])), 'title' => $r['title']];
        $config[$p['many']] = [
            'model' => "App\\Models\\$Model", 'one' => words($p['one']), 'many' => words($p['many']),
            'fields' => array_column($p['fields'], 'label', 'name'),
            'title' => $p['title'], 'long' => array_column(array_filter($p['fields'], fn ($f) => $f['type'] === 'textarea'), 'name'),
            'relations' => $relCfg,
        ];
    }

    put('config/panels.php', "<?php\n\nreturn " . q($config) . ";\n");

    put('app/Exports/ArrayExport.php', <<<'PHP'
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
PHP . "\n");

    put('app/Http/Controllers/ExportController.php', <<<'PHP'
<?php

namespace App\Http\Controllers;

use App\Exports\ArrayExport;
use Barryvdh\DomPDF\Facade\Pdf;
use Maatwebsite\Excel\Facades\Excel;

class ExportController extends Controller
{
    private function panel(string $key): array
    {
        $panel = config("panels.$key");
        abort_unless($panel, 404);

        return $panel;
    }

    private function cell($value): string
    {
        if ($value instanceof \DateTimeInterface) {
            return $value->format('Y-m-d');
        }
        if (is_bool($value)) {
            return $value ? 'Yes' : 'No';
        }

        return (string) $value;
    }

    private function row($record, array $panel): array
    {
        return array_map(fn ($name) => $this->cell($record->{$name}), array_keys($panel['fields']));
    }

    private function sorted($records)
    {
        return $records->sortBy('display_name', SORT_NATURAL | SORT_FLAG_CASE)->values();
    }

    private function respond(string $format, string $title, array $headings, array $rows, string $file, ?string $subtitle = null)
    {
        if ($format === 'xlsx') {
            return Excel::download(new ArrayExport($headings, $rows), $file . '.xlsx');
        }

        return Pdf::loadView('pdf.report', compact('title', 'subtitle', 'headings', 'rows'))
            ->setPaper('a4', count($headings) > 4 ? 'landscape' : 'portrait')
            ->download($file . '.pdf');
    }

    // List of all records in a panel
    public function list(string $panel, string $format)
    {
        $cfg = $this->panel($panel);
        $methods = array_column($cfg['relations'], 'method');
        $headings = array_values($cfg['fields']);
        foreach (array_keys($cfg['relations']) as $key) {
            $headings[] = config("panels.$key.many");
        }

        $rows = $this->sorted($cfg['model']::withCount($methods)->get())
            ->map(function ($record) use ($cfg) {
                $row = $this->row($record, $cfg);
                foreach (array_keys($cfg['relations']) as $key) {
                    $row[] = $record->{$key . '_count'};
                }

                return $row;
            })
            ->all();

        return $this->respond($format, $cfg['many'], $headings, $rows, $panel);
    }

    // One record -> only its connected records (or its own details)
    public function record(string $panel, int $id, string $target, string $format)
    {
        $cfg = $this->panel($panel);
        $record = $cfg['model']::findOrFail($id);
        $subtitle = $cfg['one'] . ': ' . $record->display_name;

        if ($target === 'details') {
            $rows = [];
            foreach ($cfg['fields'] as $name => $label) {
                $rows[] = [$label, $this->cell($record->{$name})];
            }

            return $this->respond($format, $cfg['one'] . ' Details', ['Field', 'Value'], $rows, "$panel-$id", $subtitle);
        }

        abort_unless(isset($cfg['relations'][$target]), 404);
        $relation = $cfg['relations'][$target];
        $other = $this->panel($target);

        $extra = array_diff(array_keys($cfg['fields']), $cfg['title'], $cfg['long']);
        foreach (array_slice($extra, 0, 3) as $name) {
            $subtitle .= ' | ' . $cfg['fields'][$name] . ': ' . $this->cell($record->{$name});
        }

        $rows = $this->sorted($record->{$relation['method']}()->get())
            ->map(fn ($r) => $this->row($r, $other))
            ->all();

        return $this->respond($format, $relation['title'], array_values($other['fields']), $rows, "$panel-$id-$target", $subtitle);
    }
}
PHP . "\n");

    put('resources/views/pdf/report.blade.php', <<<'PHP'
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
PHP . "\n");

    file_put_contents('routes/web.php', "\n" . <<<'PHP'
// ---- Exports (PDF / Excel) ----
Route::get('/login', fn () => redirect('/admin/login'))->name('login');

Route::middleware('auth')->prefix('export')->name('export.')->group(function () {
    Route::get('{panel}/{format}', [\App\Http\Controllers\ExportController::class, 'list'])->name('list')->whereIn('format', ['pdf', 'xlsx']);
    Route::get('{panel}/{id}/{target}/{format}', [\App\Http\Controllers\ExportController::class, 'record'])->name('record')->whereNumber('id')->whereIn('format', ['pdf', 'xlsx']);
});
PHP . "\n", FILE_APPEND);

    // ---- dashboard widgets
    $widget = fn (string $class, string $code) => put("app/Filament/Widgets/$class.php", "<?php\n\nnamespace App\\Filament\\Widgets;\n\n$code\n");

    $stats = [];
    foreach ($P as $p) $stats[] = "Stat::make(" . q('Total ' . words($p['many'])) . ", \\App\\Models\\" . studly($p['one']) . "::count()),";
    $widget('TotalsOverview', fill(<<<'PHP'
use Filament\Widgets\StatsOverviewWidget;
use Filament\Widgets\StatsOverviewWidget\Stat;

class TotalsOverview extends StatsOverviewWidget
{
    protected static ?int $sort = 1;

    protected function getStats(): array
    {
        return [
            __STATS__
        ];
    }
}
PHP, ['__STATS__' => implode("\n            ", $stats)]));

    foreach ($spec['charts'] ? $spec['links'] : [] as $k => $l) {
        $A = $P[$l['a']]; $B = $P[$l['b']];
        $AM = studly($A['one']); $BM = studly($B['one']);
        $vars = ['__A__' => $AM, '__B__' => $BM, '__RELA__' => lcfirst(studly($A['many'])), '__RELB__' => lcfirst(studly($B['many'])),
                 '__COUNT__' => $A['many'] . '_count', '__AMANY__' => words($A['many']), '__BMANY__' => words($B['many']),
                 '__BONE__' => words($B['one']), '__N__' => (string) ($k + 1)];

        $widget("Link" . ($k + 1) . "BarChart", fill(<<<'PHP'
use App\Models\__B__;
use Filament\Widgets\ChartWidget;

class Link__N__BarChart extends ChartWidget
{
    protected static ?string $heading = '__AMANY__ per __BONE__';

    protected static ?int $sort = __SORT__;

    protected int|string|array $columnSpan = 'full';

    protected function getType(): string
    {
        return 'bar';
    }

    protected function getData(): array
    {
        $records = __B__::withCount('__RELA__')->get();

        return [
            'datasets' => [
                [
                    'label' => '__AMANY__',
                    'data' => $records->pluck('__COUNT__')->all(),
                    'backgroundColor' => '#f59e0b',
                ],
            ],
            'labels' => $records->pluck('display_name')->all(),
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
PHP, $vars + ['__SORT__' => (string) (10 + $k * 2)]));

        $widget("Link" . ($k + 1) . "PieChart", fill(<<<'PHP'
use App\Models\__A__;
use Filament\Widgets\ChartWidget;

class Link__N__PieChart extends ChartWidget
{
    protected static ?string $heading = '__AMANY__ with vs. without __BMANY__';

    protected static ?int $sort = __SORT__;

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
                        __A__::has('__RELB__')->count(),
                        __A__::doesntHave('__RELB__')->count(),
                    ],
                    'backgroundColor' => ['#10b981', '#f59e0b'],
                ],
            ],
            'labels' => ['With __BMANY__', 'Without __BMANY__'],
        ];
    }

    protected function getOptions(): array
    {
        return [
            'scales' => ['x' => ['display' => false], 'y' => ['display' => false]],
        ];
    }
}
PHP, $vars + ['__SORT__' => (string) (11 + $k * 2)]));
    }
}

// ------------------------------------------------------------ main
[$mode, $file] = [$argv[1] ?? '', $argv[2] ?? ''];
if ($mode === 'ask') {
    do {
        $spec = askSpec();
        out();
        out('=== Summary ===');
        foreach ($spec['panels'] as $p) out(' * ' . words($p['many']) . ': ' . implode(', ', array_column($p['fields'], 'label')));
        foreach ($spec['links'] as $l) out(' * ' . words($spec['panels'][$l['a']]['many']) . ' <-> ' . words($spec['panels'][$l['b']]['many']));
        out(' * Dashboard graphs: ' . ($spec['charts'] ? 'ON' : 'OFF'));
    } while (!yes('Is this correct? (n = answer again)', true));
    file_put_contents($file, json_encode($spec, JSON_PRETTY_PRINT));
} elseif ($mode === 'build') {
    build(json_decode(file_get_contents($file), true));
    out('Panels generated.');
} else {
    fwrite(STDERR, "Usage: php gen.php ask|build spec.json\n");
    exit(1);
}
'@

try {
    if (-not (Test-Path $mysql)) { throw "mysql.exe not found at: $mysql" }
    if ($dbName -notmatch '^\w+$') { throw "Database name may only contain letters, numbers and underscores." }

    # ---------- 0. PHP extension pre-check (maatwebsite/excel + filament need these) ----------
    $mods = php -m
    foreach ($m in 'gd', 'zip', 'intl', 'fileinfo', 'mbstring') {
        if ($mods -notcontains $m) { throw "PHP extension '$m' is missing. Run 'php --ini' to find php.ini, remove the ';' before extension=$m, and re-run." }
    }

    # ---------- 1. Ask for panels, fields and relationships ----------
    $genFile  = Join-Path $env:TEMP 'panel-generator.php'
    $specFile = Join-Path $env:TEMP 'panel-spec.json'
    [System.IO.File]::WriteAllText($genFile, $generator, (New-Object System.Text.UTF8Encoding($false)))
    php $genFile ask $specFile; Check 'panel questions'

    # ---------- 2. Existing folder / database check ----------
    if (Test-Path $appName) {
        $confirm = Read-Host "Folder '$appName' already exists and will be DELETED. Continue? (y/N)"
        if ($confirm -notmatch '^[yY]') { throw "Cancelled. Nothing was changed." }
    }
    & $mysql -u root -e "CREATE DATABASE IF NOT EXISTS $dbName;"; Check 'create database'
    $tables = & $mysql -u root -N -e "SHOW TABLES FROM $dbName;"; Check 'read database'
    $migrate = 'migrate'
    if ($tables) {
        $confirm = Read-Host "Database '$dbName' is not empty. ALL its tables will be DROPPED. Continue? (y/N)"
        if ($confirm -notmatch '^[yY]') { throw "Cancelled. Re-run and use a new database name." }
        $migrate = 'migrate:fresh'
    }
    if (Test-Path $appName) { Remove-Item -Recurse -Force $appName }

    # ---------- 3. Laravel 10 ----------
    composer create-project "laravel/laravel:^10.0" $appName --no-interaction --prefer-dist --no-scripts; Check 'create-project'
    Set-Location $appName
    composer config --no-interaction audit.block-insecure false
    composer install --no-interaction --prefer-dist; Check 'composer install'
    if (-not (Test-Path .env)) { Copy-Item .env.example .env }
    php artisan key:generate --ansi; Check 'key:generate'

    # ---------- 4. Filament 3 + export packages ----------
    composer require "filament/filament:3.*" -W --prefer-dist --no-interaction; Check 'filament'
    composer require "maatwebsite/excel:3.1.*" "barryvdh/laravel-dompdf:2.*" -W --prefer-dist --no-interaction; Check 'excel/pdf packages'
    php artisan filament:install --panels --no-interaction; Check 'filament:install'

    # ---------- 5. .env + timezone ----------
    $envLines = Get-Content .env | ForEach-Object {
        $_ -replace '^#?\s*DB_CONNECTION=.*', 'DB_CONNECTION=mysql' `
           -replace '^#?\s*DB_DATABASE=.*', "DB_DATABASE=$dbName" `
           -replace '^#?\s*DB_USERNAME=.*', 'DB_USERNAME=root' `
           -replace '^#?\s*DB_PASSWORD=.*', 'DB_PASSWORD='
    }
    if (-not ($envLines -match '^DB_DATABASE=')) { $envLines += "DB_DATABASE=$dbName" }
    $envLines | Set-Content .env
    $cfg = [System.IO.File]::ReadAllText((Join-Path (Get-Location).Path 'config\app.php'))
    $cfg = $cfg -replace "'timezone' => 'UTC'", "'timezone' => 'Asia/Manila'"
    Write-File 'config\app.php' $cfg

    # ---------- 6. Generate migrations, models, panels, exports, widgets ----------
    php $genFile build $specFile; Check 'generate panels'

    # ---------- 7. Migrate, admin user, clear caches, serve ----------
    php artisan $migrate --no-interaction; Check 'migrate'
    php artisan make:filament-user --name="Admin" --email="$adminEmail" --password="$adminPass"; Check 'make:filament-user'
    php artisan optimize:clear | Out-Null

    Write-Host "`nDone. Open http://127.0.0.1:8000/admin  ($adminEmail / $adminPass)`n" -ForegroundColor Green
    php artisan serve
}
catch {
    Write-Host "`nERROR: $_" -ForegroundColor Red
    return
}
