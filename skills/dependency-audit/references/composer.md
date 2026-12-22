# Composer (PHP) ecosystem

Loaded by Phase 0 when `composer.json` is found. It replaces the npm-family tooling for D1-D5 and
D11, and gives the PHP reading of D6-D9. D10 (git history) is the same for every language. The
dimension weights, critical gates, grading and report structure in SKILL.md are unchanged, except
where a row below says otherwise.

## Read-only invocation

Every Composer call adds `--no-plugins --no-scripts`. A read-only audit must not execute
third-party plugin or script code. Never run `install`, `update`, `require`, `remove`, `bump` or
`audit --fix`-style commands. Prefer `--locked` so the audit reads `composer.lock` and needs no
`vendor/`. `composer audit` exits 1 when it finds advisories (and 2 for abandoned packages under `--abandoned=fail`).
That is a successful scan, so wrap it in `run_scanner` (`../../../shared/includes/scanner-invocation.md`).

## Preflight

| composer.json | composer.lock | vendor/ | Action |
|---|---|---|---|
| Yes | Yes | Yes | Full audit. |
| Yes | Yes | No | Proceed. D1/D2/D4/D11 read the lockfile (`--locked`). D3 tools need `vendor/`: use the grep fallback and say so in the Tool column. Never STOP for a missing `vendor/`. |
| Yes | No | any | Application (`type` is `project` or absent): D1 capped at 6/15, missing lockfile = CRITICAL (D1.5). Library (`"type": "library"`): no committed lock is normal Composer practice, so it is not a finding. Audit the constraints in `composer.json`. |
| No | -- | -- | Not this ecosystem. |

Also record:
- the Composer version (`composer --version`). Below 2.4 there is no `composer audit`; a Composer older
  than the `--abandoned` option rejects it. When it does, drop `--abandoned=report` and read the abandoned flag
  from `composer outdated` instead. If `audit` still rejects an option, retry without `--locked`
  when `vendor/` exists (that audits the installed set: say so, and note any lock drift from `validate`), else use osv-scanner on `composer.lock`. Mark D1 CVEs DEGRADED only when
  none of these ran, and name the Composer version in that line.
- uncommitted changes to `composer.json` / `composer.lock` (`git status --porcelain -- composer.json composer.lock`).
  Audit the working tree as it is and write `Manifest state: dirty (uncommitted changes)` in the
  report Metadata. A dirty manifest is not a finding and not a reason to stop.
- whether `composer` itself is missing. If it is, parse `composer.lock` as JSON (`packages`,
  `packages-dev`: name, version, license, source, dist, autoload, type, abandoned) and run
  osv-scanner for D1. With no scanner, D1 CVEs are INSUFFICIENT DATA, never "0 found".

Framework detection (for the D8 layers and the D3 false-positive rules):

| Signal in composer.json `require` | Framework |
|---|---|
| `laravel/framework` | Laravel |
| `symfony/framework-bundle` | Symfony |
| `yiisoft/yii2` | Yii2 |
| `drupal/core*`, `johnpbloch/wordpress*`, `roots/wordpress` | Drupal / WordPress (GPL ecosystem, see D4) |

## Tool availability (run in parallel)

```bash
composer --version
run_scanner composer audit --no-plugins --no-scripts --locked --format=json --abandoned=report \
  || echo "composer audit failed (option rejected by an older Composer, or unreachable advisories): apply the version fallback above; DEGRADED only if none of it runs"
composer outdated --no-plugins --no-scripts --direct --locked --format=json \
  || composer outdated --no-plugins --no-scripts --direct --format=json   # older Composer: no --locked, needs vendor/
composer licenses --no-plugins --no-scripts --locked --no-dev --format=json \
  || composer licenses --no-plugins --no-scripts --no-dev --format=json   # production set
composer validate --no-plugins --no-scripts --no-check-publish --no-check-all || echo "validate exit=$? (drift found, D1.5 -- not a tool failure)"
run_scanner osv-scanner --format json --lockfile composer.lock || echo "DEGRADED: osv-scanner not installed"
# Optional analysers: use only if already present, never install them
ls vendor/bin/composer-unused vendor/bin/composer-require-checker vendor/bin/deptrac \
   vendor/bin/phpmetrics vendor/bin/pdepend 2>/dev/null
ls deptrac.yaml deptrac.yml depfile.yaml 2>/dev/null
```

JSON key names vary between Composer versions (for example `installed` vs `locked` in
`outdated`). Read the keys that are present rather than assuming one.

## Dimension mapping

### D1 Supply chain (critical gate unchanged)

| Check | Composer reading |
|---|---|
| Known CVEs | `composer audit --locked` advisories (+ osv-scanner). Production = packages in `packages`, not `packages-dev`. A dev-only CVE is at most MEDIUM. |
| Install scripts | Root `scripts` entries (`pre-/post-install-cmd`, `pre-/post-update-cmd`, `post-autoload-dump`, `post-root-package-install`), and dependencies of `"type": "composer-plugin"`. Plugins are the Composer equivalent of npm `postinstall`. |
| Signature verification | Not applicable: Composer has no package signing. Exclude the check and score D1 over the remaining checks. Say so in Notes. |
| Git dependencies | `repositories` entries of type `vcs`/`git`/`github`/`path`, and locked packages with `dev-*` versions or `source` but no `dist`. A `path` repository in production = HIGH. |
| Lockfile integrity | `composer validate` reports "lock file is not up to date". `composer.lock` is git-ignored or uncommitted in an application. CI runs `composer update` instead of `composer install`. |

### D2 Freshness

- Major lag: `composer outdated --direct` rows whose `latest-status` is `update-possible` (a
  major or other semver-incompatible update).
- Maintenance: the `abandoned` flag (from audit `--abandoned=report` or outdated JSON) = HIGH, with
  the suggested replacement when Packagist names one.
- Platform EOL: the `require.php` lower bound and `config.platform.php` against the PHP versions
  still receiving security fixes. Also check the framework major against its vendor's support
  policy. Allowing an EOL PHP version = HIGH. Look the dates up (php.net supported versions,
  endoflife.date) unless `--no-api` is set. Never use dates remembered from training.

### D3 Dead dependencies

Tools, in order of preference (1 and 2 run code from the project's `vendor/`: use them only on
trusted code; on an untrusted checkout go straight to 3):
1. `vendor/bin/composer-unused --output-format=json` for unused `require` entries.
2. `vendor/bin/composer-require-checker check composer.json` for phantom dependencies: symbols used
   from a package that is only installed transitively.
3. Grep fallback (always available). For each package, take its namespaces from `composer.lock`
   `autoload.psr-4` / `psr-0` / `classmap`, then search the project's own code (`app/`, `src/`,
   `config/`, `routes/`, `database/`, `bootstrap/`, `tests/` for dev, and Blade/Twig templates)
   for `use Vendor\Ns`, `\Vendor\Ns\` and `Vendor\Ns\Foo::class`. A package that only autoloads
   `files` (global helper functions) cannot be judged by namespace. Grep for its function names,
   or mark it INSUFFICIENT DATA rather than unused.

Composer false positives. Never report these as unused:
- platform requirements: `php`, `ext-*`, `lib-*`, `composer-plugin-api`, `composer-runtime-api`
- Laravel packages registered by auto-discovery (`extra.laravel.providers` / `aliases` in the
  package's own composer.json), unless the root lists them in `extra.laravel.dont-discover`
- Symfony bundles enabled in `config/bundles.php`; Yii2 extensions configured in `config/*.php`
  (`components`, `modules`, `bootstrap`)
- packages referenced only from config arrays (drivers, providers, middleware, queue/mail/cache
  transports) or by string class names
- Composer plugins and installers (`type: composer-plugin`, `composer/installers`) and
  `type: metapackage`
- tools run from `vendor/bin` (phpunit, pest, phpstan, psalm, pint, php-cs-fixer, rector,
  deptrac): these belong in `require-dev`. In `require` they are a MEDIUM "dev tool in
  production deps" finding, not a dead dependency.

### D4 Licences (critical gate restated for server-side PHP)

Source: `composer licenses --locked --no-dev`. A PHP application served over the network is not
distributed to its users, so:
- AGPL (any version) in production deps of a network-served closed-source app → **gate fires**.
- GPL in production deps → the gate fires only when the app is distributed (installed on
  customer premises, shipped as a product, or a published `type: library`). For a SaaS backend
  that is never distributed, report HIGH and state the distribution assumption in the finding.
- Drupal/WordPress projects and their modules/plugins are GPL by design. Not a finding.
- Missing `license` in the lock entry = MEDIUM (unknown licence).

### D5 Bundle weight

SKIPPED for Composer: PHP dependencies do not ship a client bundle. When the project also has a
`package.json` (Laravel/Symfony with Vite, Mix or Encore), D5 is scored from the npm ecosystem.

### D6 Circular dependencies (critical gate restated for PHP)

PHP autoloads classes lazily, so two classes that `use` each other do not cause the
initialisation-order bug an ES-module cycle causes. The D6 gate fires for PHP on:
- a **constructor-injection cycle** the container must resolve: A's constructor takes B and B's
  takes A, directly or through a chain. Laravel recurses until memory or nesting limits are hit.
  Symfony throws `ServiceCircularReferenceException`. Find it by following constructor parameter
  types between injectable classes (services, actions, repositories, jobs, listeners).
- `require`/`include` cycles between legacy files that have top-level side effects.

Namespace/module-level cycles through `use` statements (module A ↔ module B) are a design
finding: HIGH for a cycle of 4+ modules, MEDIUM otherwise. They never fire the gate.
`find_circular_deps` is the first tool. If it reports zero analysed PHP files, its result is
INSUFFICIENT DATA, not "0 cycles". Then build the graph from `use` statements per namespace
directory.

### D7 Coupling

`fan_in_fan_out` first. `vendor/bin/phpmetrics` (afferent/efferent coupling, instability per
class) or `vendor/bin/pdepend --summary-xml` (`ca`/`ce`) give Ca/Ce/I when they are present.
Laravel facades (`DB::`, `Cache::`, `Http::`) and global helpers hide coupling from import
counts, so count them as dependencies too. Vendor lock-in: SDK namespaces (`Aws\`, `Stripe\`,
`Google\`, `Twilio\`…) referenced from 20+ files with no adapter = MEDIUM.

### D8 Architecture boundaries

When a deptrac config exists and the code is trusted (a `deptrac.php` config runs code), run
`vendor/bin/deptrac analyse --no-progress` (use its JSON formatter if the installed version supports
it) and cite its violations. It exits 1 when it finds violations: that is a result, not a failure. Also check that the
config's layers cover the source directories. A directory outside every layer is unenforced. A
project that already enforces deptrac in CI still gets this coverage check. Without deptrac, use
`check_boundaries` and the default layers:

| Framework | Allowed direction | Typical violation |
|---|---|---|
| Laravel | Http (Controllers, Middleware, Requests) → Services/Actions/Jobs → Models/Repositories | a Model or Job importing `App\Http\…`; queries inside Blade views |
| Symfony | Controller → Service → Repository/Entity | Entity or Repository depending on Controller/Form |
| Yii2 | controllers → models/components → (db) | views running queries, models using controllers |

Secret in client (CRITICAL gate) for PHP means a server secret that reaches the browser:
`config('…secret…')`, `env('…KEY…')` or credentials echoed into Blade/Twig/JS globals; Inertia
shared props or Livewire public properties carrying them; secrets in `.env` keys with `VITE_` /
`MIX_` prefixes, which are compiled into the JS bundle.

### D9 Barrel files

SKIPPED for Composer: PHP has no re-export modules. Score D9 only from a `package.json`
ecosystem when one is present.

### D11 Supply-chain integrity

| Check | Composer reading |
|---|---|
| Typosquatting | Near-miss `vendor/package` names of popular packages (`laravel/framwork`, `guzzlehttp/guzle`, `symfony/consol`) and look-alike vendors (`larave1/…`). |
| Dependency confusion | Private packages come from `repositories` (vcs, composer/Satis, Private Packagist, path). Composer 2 treats every repository as canonical by default: a package found in a higher-priority repository is not looked up on packagist.org. Exposure = a private repository marked `"canonical": false`, `only`/`exclude` filters that leave private names resolvable from packagist.org, or a private name required with no declared repository providing it. Check the configuration only. Never send private package or vendor names to packagist.org or any other external API. |
| Malicious-package signals | Root `scripts` running `curl`/`wget`/`base64_decode`/`eval`/remote downloads. `config.allow-plugins` set to `true` (all plugins allowed) = HIGH. Unlisted plugins are prompted or blocked by Composer ≥2.2, so absence alone is not a finding. A plugin outside the well-known set (`composer/installers`, `symfony/flex`, `symfony/runtime`, `php-http/discovery`, `phpstan/extension-installer`, `pestphp/pest-plugin`, `dealerdirect/phpcodesniffer-composer-installer`, `wikimedia/composer-merge-plugin`) gets reviewed and named in the finding. |
| Lockfile integrity | Same as D1. An empty `dist.shasum` is normal for GitHub-hosted dist archives, not a finding. |
| Provenance / signing | Not applicable: Composer has no package signing. Exclude the check and say so in Notes. |
| SBOM | A CycloneDX SBOM from `cyclonedx/cyclonedx-php-composer` (`composer CycloneDX:make-sbom`) or an equivalent generated in CI. None = MEDIUM. |

## Report and routing

- Metadata `Package Manager`: `composer <version>`. In a polyglot project, list both (`composer 2.x + npm`).
- Dimension table `Tool Used`: name the Composer tool (`composer audit`, `composer outdated`,
  `composer-unused / grep`, `composer licenses`, `deptrac / check_boundaries`, …).
- Findings cite `composer.json:LINE`, a `composer.lock` package name, or the PHP `file:LINE`.
- Next steps: CVE → `composer update vendor/pkg --with-dependencies` (the user runs it, never the
  audit); abandoned → the replacement package; unused → `composer remove vendor/pkg`; phantom →
  `composer require vendor/pkg`; DI cycle or layer violation → `zuvo:refactor [file]`.
