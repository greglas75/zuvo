# PHP stack reference (Laravel, Symfony, Yii2, plain PHP)

> Shared by every skill that has to find PHP files, routes, tests, env access, ORM calls or views.
> A skill loads this file when the project is PHP: `composer.json` at the project root (or above
> the target path), or — for a plain PHP app with no Composer — its own `*.php` files outside
> `vendor/` (for example under `public/`, `web/` or `htdocs/`). It uses the rows its dimensions need. It replaces the JS/TS globs and patterns for the
> PHP part of the project. In a polyglot repo (Laravel + Vite/Inertia) apply both: this file
> for PHP, the skill's own rows for `resources/js`.
>
> A dimension that finds nothing with these patterns reports **INSUFFICIENT DATA**, not PASS
> and not N/A, unless the skill states why that dimension cannot apply to PHP.

## 1. Detection

`composer.json` present → PHP. The framework comes from `require` in `composer.json`:

| Signal | Framework | Layout hint |
|---|---|---|
| `laravel/framework` | Laravel | `app/`, `routes/`, `config/`, `database/`, `resources/views/`, `bootstrap/app.php` |
| `symfony/framework-bundle` | Symfony | `src/`, `config/`, `templates/`, `migrations/`, `public/index.php` |
| `yiisoft/yii2` + `web/` + `controllers/` | Yii2 basic | `controllers/`, `models/`, `components/`, `commands/`, `views/`, `config/`, `modules/`, `widgets/`, `migrations/` |
| `yiisoft/yii2` + `common/` + `frontend/`/`backend/` | Yii2 advanced | each app dir has its own `controllers/ models/ views/ config/`; `console/migrations/` |
| `livewire/livewire` | Livewire (on Laravel) | `app/Livewire/` (or `app/Http/Livewire/`), `resources/views/livewire/` |
| `inertiajs/inertia-laravel` | Inertia (on Laravel) | pages in `resources/js/Pages/` — audit them with the skill's JS/TS rows |
| none of the above | plain PHP | PSR-4 dirs from `composer.json` `autoload`, else `src/` |

The PSR-4 map in `composer.json` (`autoload.psr-4`, `autoload-dev.psr-4`) is the authoritative
namespace → directory map. Use it for test ↔ source pairing and for namespace-level graphs.

## 2. Always exclude

`vendor/`, `node_modules/`, `storage/`, `bootstrap/cache/`, `var/` (Symfony cache/log),
`runtime/` (Yii2), `web/assets/` and `*/web/assets/` (Yii2 published assets), `public/build/`,
`public/vendor/`, `.phpunit.cache/`, `.phpunit.result.cache`. Third-party code in `vendor/` is
thousands of files: a scan or count that includes it is wrong, not merely noisy.

```bash
find . -name '*.php' -not -path '*/vendor/*' -not -path '*/node_modules/*' -not -path '*/storage/*' \
  -not -path '*/bootstrap/cache/*' -not -path '*/var/*' -not -path '*/runtime/*' -not -path '*/web/assets/*'
```

CodeSift: pass `file_pattern="*.php"` (views: `*.blade.php`, `*.twig`) instead of a `*.{ts,tsx}`
pattern, and drop results under the paths above.

## 3. Source scope (what counts as the project's own code)

| Framework | Code scope |
|---|---|
| Laravel | `app/`, `routes/`, `config/`, `database/`, `resources/views/`, `bootstrap/app.php` |
| Symfony | `src/`, `config/`, `templates/`, `migrations/` |
| Yii2 basic | `controllers/`, `models/`, `components/`, `commands/`, `modules/`, `widgets/`, `views/`, `config/`, `migrations/` |
| Yii2 advanced | `common/`, `frontend/`, `backend/`, `console/`, `api/` (whichever exist) |
| plain PHP | PSR-4 dirs from `composer.json`, else `src/`, `lib/`, `public/` |

Role by location and suffix (PHP files are PascalCase, so `*.controller.*` never matches):

| Role | Laravel | Symfony | Yii2 |
|---|---|---|---|
| Controller | `app/Http/Controllers/**/*Controller.php` | `src/Controller/**/*Controller.php` | `**/controllers/*Controller.php` (`action*` methods) |
| Service / action | `app/Services/`, `app/Actions/`, `*Service.php`, `*Action.php` | `src/Service/`, `*Service.php` | `components/`, `services/`, `*Service.php` |
| Model / entity | `app/Models/` (`extends Model`) | `src/Entity/` (`#[ORM\Entity]`) | `models/` (`extends ActiveRecord`) |
| Repository | `app/Repositories/`, `*Repository.php` | `src/Repository/` | `*Repository.php`, `*Query.php` (`ActiveQuery`) |
| Job / command | `app/Jobs/`, `app/Console/Commands/` | `src/Command/`, `src/MessageHandler/` | `commands/`, `console/controllers/`, queue jobs |
| Middleware / filter | `app/Http/Middleware/` | `src/EventSubscriber/`, `src/EventListener/` | controller `behaviors()`, `components/*Filter.php` |
| Form / validation | `app/Http/Requests/*Request.php` | `src/Form/` | model `rules()` |

## 4. Views and templates

| Engine | Files | Raw (unescaped) output | Components |
|---|---|---|---|
| Blade | `resources/views/**/*.blade.php` | `{!! $x !!}` | `<x-name>`, `resources/views/components/`, `@include`, `@livewire` |
| Twig | `templates/**/*.twig` | `{{ x\|raw }}`, `{% autoescape false %}` | `{% include %}`, `{% embed %}`, Twig components |
| Yii2 views | `**/views/**/*.php` | `<?= $x ?>` without `Html::encode()`; `Html::decode` | widgets `Foo::widget([...])`, `$this->render()` |
| Plain PHP | `*.php` / `*.phtml` templates | `<?= $x ?>` / `echo $x` without `htmlspecialchars` | `include`/`require` partials |
| Livewire | Blade views + `app/Livewire/*.php` | as Blade | `wire:model`, `wire:click`, `wire:keydown` |
| Alpine (in Blade) | inline | `x-html` | `x-on:` / `@click` / `@keydown` |

All of these are **server-rendered**: their HTML is in the response without client JS. Head/meta
tags are usually in a layout (`resources/views/layouts/*.blade.php`, `templates/base.html.twig`,
`views/layouts/main.php`), set via `@section('title')`, `{% block title %}` or `$this->title`.

## 5. Routes and entry points

| Framework | Where routes are declared | Endpoint grep |
|---|---|---|
| Laravel | `routes/web.php`, `routes/api.php`, `routes/*.php`; `bootstrap/app.php` (11+) or `app/Http/Kernel.php` for middleware | `Route::(get\|post\|put\|patch\|delete\|options\|any\|match\|resource\|apiResource\|resources\|apiResources\|view\|redirect\|fallback\|livewire)\(` plus fluent chains (`Route::middleware(…)->group(…)`, `->prefix()`, `->controller(X::class)->group()` whose inner `Route::get('x', 'method')` names a method of X) ; `php artisan route:list --json` when the app boots |
| Symfony | `#[Route(...)]` attributes in `src/Controller/`, `config/routes.yaml`, `config/routes/*.yaml` | `#\[Route\(` ; `bin/console debug:router --format=json` when the app boots |
| Yii2 | controller `action<Name>()` methods (route `controller-id/action-name`), `urlManager.rules` in `config/web.php` / `config/main.php`, REST `yii\rest\UrlRule` | `public function action[A-Z]` ; `'rules' =>` ; `public function actions()` maps (standalone actions such as `yii\rest\IndexAction`, `ViewAction`, `ErrorAction` — each key is a route with no `action*()` method) |
| plain PHP | each public `*.php` under the web root, or a front controller's router | files under `public/`, `web/`, `htdocs/` |

Entry points: `public/index.php` (Laravel, Symfony), `web/index.php` (Yii2), `artisan`,
`bin/console`, `yii`. Running `artisan`/`bin/console`/`yii` BOOTS the app: every service provider
runs with whatever `.env` is present (database, mail and API credentials included). The static greps
are the default; use `route:list` / `debug:router` only on trusted code with no production
credentials in `.env` or in the shell environment (list names only, never values:
`env | cut -d= -f1 | grep -E 'DB_|DATABASE_URL|APP_KEY'`; also `.env.local` / `.env.production.local`),
and never `migrate`. Yii2 `commands/` and `console/controllers/`
(`yii\console\Controller`) are CLI commands, not HTTP routes.

## 6. Request input, validation, authorization

| Concern | Laravel | Symfony | Yii2 | Plain PHP |
|---|---|---|---|---|
| Input sources | `$request->input/query/post/all/get/json()`, `request()`, `Request::` | `$request->query->get`, `$request->request->get`, `$request->getContent()`, `#[MapRequestPayload]` | `Yii::$app->request->get()/post()/getBodyParams()` | `$_GET`, `$_POST`, `$_REQUEST`, `$_COOKIE`, `$_SERVER`, `php://input` |
| Validation | `FormRequest::rules()`, `$request->validate()`, `Validator::make()` | Validator `#[Assert\…]`, Form types | model `rules()` + `load()` + `validate()` | `filter_input`, manual checks |
| Mass assignment | `$fillable` / `$guarded`; danger: `Model::create($request->all())`, `->fill($request->all())`, `$guarded = []` | Form `allow_extra_fields`, deserializing into entities | `load()` with attributes in `safe` rules / scenarios | `extract($_POST)` |
| Authorization | `auth` middleware, Policies/Gates (`$this->authorize`, `Gate::allows`, `->can()`, `@can`) | `#[IsGranted]`, voters, `access_control` in `config/packages/security.yaml` | `behaviors()` with `AccessControl`, RBAC `Yii::$app->user->can()` | session checks |
| CSRF | `VerifyCsrfToken` / `ValidateCsrfToken`, `@csrf`, `$except` list | Form CSRF, `csrf_token()` | `enableCsrfValidation`, `Html::csrfMetaTags()` | manual token |
| Uploads | `$request->file()`, `UploadedFile`, `Storage::` | `UploadedFile`, `$request->files` | `UploadedFile::getInstance(s)()` | `$_FILES`, `move_uploaded_file` |

## 7. Dangerous sinks

- SQL: `DB::raw`, `whereRaw`, `selectRaw`, `orderByRaw`, `havingRaw`, `DB::statement/select` with
  concatenation; Doctrine `createQuery`/`executeQuery`/`executeStatement` with concatenation;
  Yii `createCommand($sql)` / `->where("col = $x")` with interpolation; `mysqli_query`, `PDO::query`
  with concatenation. Bound parameters (`?`, `:name`, array conditions) are the safe form.
- Code/command: `eval`, `exec`, `shell_exec`, `system`, `passthru`, `proc_open`, `popen`, backticks, `Process::fromShellCommandline`. Legacy PHP only (removed in PHP 8):
  `assert` with a string, `create_function`, `preg_replace` with `/e`.
- Deserialization: `unserialize()` on input (safe only with `['allowed_classes' => false]`),
  `phar://` paths.
- File: `include`/`require` with a variable path, `file_get_contents`/`fopen` with user URLs (SSRF),
  `Storage::` paths from input.
- Output: the raw forms in §4.

## 8. Environment and configuration

- Files: `.env`, `.env.example` (Laravel), `.env`, `.env.local`, `.env.<env>` (Symfony), Yii2 has
  no standard: `config/params*.php`, `config/db.php`, often `.env` via `vlucas/phpdotenv`.
- Access: `env('X', 'default')`, `getenv('X')`, `$_ENV['X']`, `$_SERVER['X']`, Symfony
  `%env(X)%` / `%env(int:X)%` in YAML, `$container->getParameter()`.
- Laravel rule: `env()` belongs only in `config/*.php`; elsewhere it returns `null` once
  `php artisan config:cache` has run. Application code reads `config('x.y')`.
- Validation of required vars: `Dotenv::createImmutable(...)->required([...])->notEmpty()`,
  Symfony env processors with `.env` defaults and `secrets:` vault, a config class that throws
  on missing values. Laravel has no built-in required-env check: a failing `config()` access or
  a boot-time assertion is the usual form.
- Client exposure: `VITE_*` and `MIX_*` variables are compiled into the JS bundle; values passed
  to Blade/Twig/Inertia shared props or `window.*` reach the browser.

## 9. Database / ORM

| | Eloquent (Laravel) | Doctrine (Symfony) | Yii2 ActiveRecord |
|---|---|---|---|
| Models | `app/Models/*` `extends Model` | `src/Entity/*` `#[ORM\Entity]` | `models/*` `extends ActiveRecord` |
| Eager load | `with()`, `load()`, `loadMissing()`, `$with` property | `JOIN FETCH` in DQL, `fetch: 'EAGER'` | `with()`, `joinWith()` |
| N+1 smell | relation property accessed in a loop without `with()`; `Model::preventLazyLoading()` absent | lazy association traversed in a loop | relation getter in a loop without `with()` |
| Batching | `chunk()`, `chunkById()`, `lazy()`, `cursor()` | `toIterable()`, batch `flush()`/`clear()` | `batch()`, `each()` |
| Unbounded read | `Model::all()`, `->get()` without `limit`/`paginate` | `findAll()` | `->all()` without `limit` |
| Raw SQL | `DB::select/statement`, `*Raw()` | `$conn->executeQuery()` | `createCommand()` |
| Migrations | `database/migrations/*.php` (Schema builder: `Schema::table`, `dropColumn`, `->change()`, `$table->index()`) | `migrations/Version*.php` (`$this->addSql('…')`) | `migrations/m*.php` / `console/migrations/` (`createTable`, `addColumn`, `dropColumn`, `createIndex`) |
| Transactions | `DB::transaction(fn…)` | `$em->wrapInTransaction()` | `Yii::$app->db->beginTransaction()` / `transaction()` |

Connections: PHP-FPM is shared-nothing — each request opens (or reuses a persistent) connection
and there is no application-level pool to configure. "No connection pool in app code" is the
normal state, not a defect. What matters instead: FPM `pm.max_children` × workers versus the
database `max_connections`, `PDO::ATTR_PERSISTENT` use, and an external pooler (PgBouncer,
ProxySQL) when many workers share a database. Long-running workers (Octane, RoadRunner, Swoole,
queue workers) do keep connections and need reconnect handling.

## 10. Errors and logging

| Framework | Global error handler |
|---|---|
| Laravel ≤10 | `app/Exceptions/Handler.php` (`register()`, `report()`, `render()`) |
| Laravel 11+ | `bootstrap/app.php` → `->withExceptions(function (Exceptions $e) { … })` |
| Symfony | `kernel.exception` listener/subscriber, `framework.error_controller` |
| Yii2 | `components.errorHandler` (`errorAction`) in config; `yii\web\ErrorHandler` |
| plain PHP | `set_exception_handler`, `set_error_handler` |

Logging: Laravel `Log::` / `logger()` (config/logging.php), Symfony Monolog (`LoggerInterface`),
Yii `Yii::error/warning/info`. Debug output that must not reach production: `dd()`, `dump()`,
`var_dump`, `print_r`, `APP_DEBUG=true`, `YII_DEBUG`/`YII_ENV_DEV` true in production entry.

## 11. Tests

| Runner | Config | Files | Run | Per-test timing |
|---|---|---|---|---|
| PHPUnit | `phpunit.xml`, `phpunit.xml.dist` | `tests/**/*Test.php` | `vendor/bin/phpunit` | `--log-junit <file>` |
| Pest | `tests/Pest.php`, `vendor/bin/pest` | `tests/**/*Test.php` (`it()`/`test()` closures) | `vendor/bin/pest` | `--log-junit <file>`, `--profile` |
| Codeception (Yii2) | `codeception.yml`, `tests/*.suite.yml` | `tests/**/*Cest.php`, `tests/**/*Test.php` | `vendor/bin/codecept run [suite]` | `--xml`, `--report` |
| Laravel wrapper | — | — | `php artisan test` (runs PHPUnit/Pest) | `--log-junit` |

Pairing: by PSR-4. `tests/Unit/Services/InvoiceServiceTest.php` (namespace `Tests\Unit\Services`)
tests `app/Services/InvoiceService.php` (`App\Services`). Feature/functional tests
(`tests/Feature/`, `tests/functional/`, `*Cest.php` in acceptance suites) cover routes, not one class.

Assertions and doubles:
- PHPUnit: `$this->assertSame/assertEquals/assertTrue/assertCount/assertInstanceOf`,
  `$this->expectException()`; weak forms: `assertTrue($x !== null)`, `assertNotNull` alone,
  `assertTrue(true)`. Doubles: `$this->createMock()`, `createStub()`, `->expects($this->once())`
  (`->with()` checks arguments), Mockery `Mockery::mock()->shouldReceive()`, Prophecy.
- Pest: `expect($x)->toBe/toEqual/toBeTrue/toHaveCount/toThrow`.
- Codeception: `$I->see/seeResponseCodeIs/seeInDatabase/seeRecord`, `$this->tester->…`.
- Laravel: `$this->get()->assertStatus/assertJson`, `assertDatabaseHas`, fakes
  (`Queue::fake()`, `Mail::fake()`, `Http::fake()`, `Event::fake()`).
- Skip / focus: `$this->markTestSkipped()`, `markTestIncomplete()`, `#[Group('…')]`/`@group`,
  Pest `->skip()`, `->only()`, `->todo()`; Codeception `$scenario->skip()`, `@skip`.
- Database isolation: Laravel `RefreshDatabase` (migrate once + transaction), `DatabaseTransactions`,
  `DatabaseMigrations` (slow: migrates per test); Codeception `cleanup: true` / `transaction: true`;
  Symfony `dama/doctrine-test-bundle`.
- Speed knobs: `paratest` / `pest --parallel` / `php artisan test --parallel`, `pcov` instead of
  Xdebug for coverage, `processIsolation="false"`, `BCRYPT_ROUNDS=4` / low hashing cost in
  `phpunit.xml` `<env>`, in-memory SQLite only when the schema allows it.

## 12. Tooling (use what is installed, never install it from an audit)

| Purpose | Tools (in `vendor/bin/` or global) |
|---|---|
| Static analysis | `phpstan` (`larastan` for Laravel), `psalm` |
| Style | `pint`, `php-cs-fixer`, `phpcs` |
| Complexity / size | `phpmd`, `phpmetrics`, `pdepend`, `phploc` |
| Duplication | `jscpd` (supports PHP); `phpcpd` is abandoned |
| Architecture layers | `deptrac` (`deptrac.yaml`) |
| Refactoring | `rector` |
| Dependencies | `composer audit`, `composer outdated`, `composer-unused`, `composer-require-checker` |
| Mutation | `infection` |
| Security | `composer audit`, `psalm --taint-analysis`, `semgrep --config p/php` |

These tools read the project's own config, and that config can run code: `phpstan.neon`
`bootstrapFiles`, Psalm plugins in `psalm.xml`, a `deptrac.php` config, Rector/Infection configs.
Run them only on code you trust, never call them "read-only", and treat their non-zero exit on
findings as a successful scan (`scanner-invocation.md`): `phpstan` exits 1, `psalm` 2 and `deptrac`
1 when they find something. `psalm` exit 1 and `phpstan` exit 255 are failed runs (config or
internal error), not findings.

## 13. Packaging, CI and containers

- Install for production: `composer install --no-dev --prefer-dist --optimize-autoloader
  --no-interaction`. `composer update` in CI or a Dockerfile resolves floating versions.
- Cache in CI: the Composer cache dir (`composer config cache-files-dir`, usually
  `~/.cache/composer` or `~/.composer/cache`) keyed on `composer.lock`; GitHub Actions
  `shivammathur/setup-php` (+ `actions/cache`) or `ramsey/composer-install` (caches itself).
- Secrets: `COMPOSER_AUTH` holds registry/GitHub tokens (JSON). As an `ARG`/`ENV` in a
  Dockerfile it is baked into the image; use a BuildKit secret mount instead.
- Images: `php:*-fpm` / `php:*-apache` run as root by default (the master process; workers drop
  to `www-data`). A missing `USER` is still a finding; say which process runs as root.
- Runtime config: `opcache.enable=1`, `opcache.validate_timestamps=0` in production,
  `opcache.memory_consumption`, `realpath_cache_size`, FPM `pm` (`static`/`dynamic`/`ondemand`)
  and `pm.max_children`; `expose_php=Off`, `display_errors=Off`.
