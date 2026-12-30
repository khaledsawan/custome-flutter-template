# Feature Generator

Reads the OpenAPI client in `openapi/` and writes the data and domain layers of
each feature in `lib/features/`. Screens and state are handwritten.

## Run it

```bash
openapi-generator generate -i docs/swagger.json -g dart-dio -o openapi
(cd openapi && dart pub get && dart run build_runner build)

(cd tool/codegenerator && dart pub get)
dart run tool/codegenerator/bin/generate_features.dart

dart run build_runner build --delete-conflicting-outputs   # dependency injection
```

| Option | What it does |
|--------|--------------|
| `--check` | Changes nothing. Exits 1 when the generated code is out of date (for CI) |
| `--prune` | Also deletes generated files whose endpoint is gone |
| `--force` | Replaces generated sections that were edited by hand |
| `--config`, `-c` | Another settings file |
| `--root` | Another Flutter project |

Exit code 0 means everything worked, 1 that nothing was changed because of a
problem (or `--check` found a difference), 64 a wrong option.

## What it writes

For `PetApi`:

| File | Content |
|------|---------|
| `data/sources/pet_remote_data_source.dart` | The client class, for injection |
| `data/implements/pet_repository_imp.dart` | Calls the client through `BaseRepository.fetchData` |
| `domain/repositories/pet_repository.dart` | The interface |
| `domain/usecases/<endpoint>_use_case/` | One use case and its params per endpoint |
| `domain/usecases/params.dart`, `use_cases.dart` | Export all of them |

## Settings

[config.yaml](config.yaml) describes every setting. An unknown setting, feature
or endpoint name stops the run. The package name comes from `pubspec.yaml`.

## Your own code in generated files

Generated code sits between markers. Code and imports outside them stay:

```dart
// GENERATED START - pet - repository_interface
// This section is auto-generated. Do not edit manually.
// Checksum: 1a2b3c4d5e6f
...
// GENERATED END - pet - repository_interface
```

The checksum shows when somebody edited the section itself. The generator then
stops and names the file, so the edit isn't lost. `dart format` is fine.

## What stops a run

All files are prepared before the first one is written, so a problem leaves the
project as it was:

- the client can't be read, or a method has an unexpected shape
- a wrong setting
- an edited section, damaged markers, or a handwritten file in the way
- two endpoints that need the same file name
- a result that isn't valid Dart

## Upgrading from 1.x

1. Add `List<Object?> get props => const [];` to `Params` in
   `lib/core/model/i_params.dart`.
2. Remove `package_name` and `folders.presentation` from `config.yaml`.
3. Move caching written inside a repository to `cache` in `config.yaml`.
   Edits made with 1.x can't be noticed, so review the git diff once.
4. Params are named now: `GetPetByIdParams(petId: 1)`. Set
   `params_style: positional` to keep the old form.

## Tests

```bash
cd tool/codegenerator && dart test
```
