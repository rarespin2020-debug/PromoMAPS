# Project Guidelines

## Error codes and fixes

- When diagnosing, fixing, or reporting an application error, consult
  [ERROR_FIXES.md](../ERROR_FIXES.md) for a matching error code before
  investigating from scratch.
- Give each distinct error type a stable code in user-facing/API errors.
- When a new error is fixed, add its code, symptom, verified cause, and
  resolution to `ERROR_FIXES.md`, and add a regression test.
- When the same code reappears, verify and apply the documented fix first. If
  it does not fit, update the catalog with the newly confirmed cause rather
  than silently changing the code's meaning.

## Validation

- Run backend tests with `python3 -m unittest -v`.
- Check admin JavaScript with `node --check static/admin.js`.
