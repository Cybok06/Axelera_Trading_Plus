"""Inventory remaining document-database syntax without importing the app.

Run: python scripts/audit_supabase_migration.py
This is a static migration checklist, not a runtime or authorization test.
"""
import ast
import json
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXCLUDED = {'.git', '.venv', 'venv', 'node_modules', '__pycache__', 'tests',
            'tmp', '.test_runs', 'printer_test-main', 'Frontend',
            'Login_Page-Front_end', '.codex', '.agents', 'build', 'dist'}
OPERATIONS = set('find_one find aggregate insert_one insert_many update_one update_many '
                 'replace_one delete_one delete_many count_documents estimated_document_count '
                 'find_one_and_update find_one_and_delete bulk_write distinct '
                 'list_collection_names start_session get_collection create_index create_indexes'.split())


def group(path):
    name = Path(path).stem
    if path.startswith('scripts/') or name in {'seed_inventory_user', 'fixing', 'recover_shake_it_up_activation'}:
        return 'Maintenance scripts'
    if path.startswith('accounting_routes/') or name == 'accounting_services':
        return 'Accounting'
    if path.startswith('hr_backend/') or name in {'hr_payroll', 'recruitment'}:
        return 'HR'
    if path.startswith('customer_support_backend/'):
        return 'Customer support'
    if path.startswith('Backend/inventory/') or path.startswith('routes/inventory/') or 'inventory' in name:
        return 'Inventory'
    if path.startswith('services/') or name in {'app', 'db', 'login', 'user_model', 'auth_password_reset', 'chat', 'api_smartliving', 'login_logs'} or path.startswith('Backend/ai_assistant/'):
        return 'Shared services / authentication / APIs'
    if name.startswith('executive'):
        return 'Executive'
    if name.startswith('manager') or path.startswith('routes/manager/'):
        return 'Manager'
    if name.startswith('admin'):
        return 'Admin'
    if name.startswith('agent') or name in {'dashboard_agent', 'sales_close_agent', 'customer', 'view', 'sell', 'product', 'payment', 'todo', 'assigned_products', 'set_target', 'analysis', 'report'}:
        return 'Agent'
    return 'Shared business workflows / other routes'


def scan():
    records = []
    errors = []
    pending = [ROOT]
    while pending:
        directory = pending.pop()
        for path in sorted(directory.iterdir()):
            if path.name in EXCLUDED or path.is_symlink():
                continue
            if path.is_dir():
                pending.append(path)
                continue
            if path.suffix != '.py' or path.resolve() == Path(__file__).resolve():
                continue
            relative = path.relative_to(ROOT).as_posix()
            try:
                tree = ast.parse(path.read_text(encoding='utf-8-sig'))
            except (SyntaxError, UnicodeError, OSError) as exc:
                errors.append({'file': relative, 'error': str(exc)})
                continue
            evidence = []
            imports = []
            routes = []
            dependencies = set()
            for node in ast.walk(tree):
                if isinstance(node, (ast.Import, ast.ImportFrom)):
                    names = [node.module or ''] if isinstance(node, ast.ImportFrom) else [item.name for item in node.names]
                    dependencies.update(names)
                    for module in names:
                        if module.split('.')[0] in {'pymongo', 'bson', 'gridfs', 'motor', 'mongomock'}:
                            imports.append({'line': node.lineno, 'module': module})
                if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
                    operation = node.func.attr
                    if operation in {'route', 'get', 'post', 'put', 'patch', 'delete'} and node.args and isinstance(node.args[0], ast.Constant) and isinstance(node.args[0].value, str) and node.args[0].value.startswith('/'):
                        routes.append(node.args[0].value)
                    if operation not in OPERATIONS:
                        continue
                    receiver = ast.unparse(node.func.value)
                    # .find is also a Python string/regex/XML method. Include only
                    # database-looking receivers and document-shaped arguments.
                    if operation == 'find' and not (
                        any(word in receiver.lower() for word in ('col', 'db.', 'db[', 'users', 'payments', 'customers', 'store.'))
                        or (node.args and isinstance(node.args[0], ast.Dict))
                    ):
                        continue
                    evidence.append({'line': node.lineno, 'operation': operation, 'receiver': receiver})
            records.append({'file': relative, 'group': group(relative),
                'operations': sorted(evidence, key=lambda item: item['line']),
                'legacy_imports': imports, 'routes': sorted(set(routes)),
                'imports': sorted(dependencies)})
    modules = {row['file'][:-3].replace('/', '.'): row['file'] for row in records}
    flagged = {row['file'] for row in records if row['operations'] or row['legacy_imports']}
    for row in records:
        row['flagged_dependencies'] = sorted({modules[module] for module in row.pop('imports') if module in modules and modules[module] in flagged})
    return sorted(records, key=lambda row: (row['group'], row['file'])), errors


def main():
    records, errors = scan()
    flagged = [row for row in records if row['operations'] or row['legacy_imports']]
    summary = {'scanned_python_files': len(records), 'files_with_legacy_syntax': len(flagged),
        'files_with_document_operations': sum(bool(row['operations']) for row in records),
        'files_with_only_legacy_imports': sum(bool(row['legacy_imports']) and not row['operations'] for row in records),
        'files_with_no_direct_legacy_syntax': len(records) - len(flagged),
        'document_operation_calls': sum(len(row['operations']) for row in records),
        'parse_errors': len(errors), 'by_group': dict(sorted(Counter(row['group'] for row in flagged).items()))}
    destination = ROOT / 'docs'
    destination.mkdir(exist_ok=True)
    (destination / 'supabase-migration-audit.json').write_text(json.dumps({'summary': summary, 'errors': errors, 'files': records}, indent=2) + '\n', encoding='utf-8')
    lines = ['# Supabase migration audit', '',
        'Generated by `python scripts/audit_supabase_migration.py`. Static source inventory; rerun after changes.', '',
        f"Scanned **{len(records)}** Python files. **{len(flagged)}** contain remaining document operations or Mongo-specific imports; **{summary['files_with_document_operations']}** contain operation calls. Parse errors: **{len(errors)}**.", '',
        'These are files to convert or clean up, not confirmed failing endpoints. Some legacy helpers are unused or replaced by native route delegates. No direct legacy syntax does not prove a file is migrated: it can call an unmigrated service. Role grouping is based on file responsibility and naming; shared endpoints can serve several roles. `create_index` and `get_collection` are compatibility declarations in the current SQL registry, but require migration review. BSON-only files need identifier cleanup, not necessarily query conversion.', '',
        'The JSON companion contains every scanned file, line-level evidence, route strings (without blueprint prefixes), and directly imported flagged local modules. Dynamic imports, imported symbols, indirect dependencies, and arbitrary collection aliases require manual review.', '',
        '## Recommended order', '',
        '1. Shared ownership/branch scoping, printer permissions and receipt services used by agent workflows.',
        '2. Remaining agent accounts, leads, reports, payroll, complaints, activation, targets and dashboard actions.',
        '3. Inventory settings/locations, recipes/product cards, stocktaking, branch orders, suppliers, procurement and funding.',
        '4. Manager and admin operations that create or modify agent/customer/payment records.',
        '5. Executive reports and controls; HR and customer support; accounting transactions and reports.',
        '6. Maintenance scripts and legacy helpers, followed by removal of Mongo-specific dependencies once consumers are gone.', '',
        'Each workflow requires matching SQL schema and permissions, native queries, atomic financial/stock writes, response compatibility and meaningful verification. Do not replace these calls mechanically or recreate a Mongo query adapter.', '']
    for category in sorted(summary['by_group']):
        lines += [f'## {category} ({summary["by_group"][category]} files)', '', '| File | Operation calls | Mongo imports | Evidence line |', '| --- | ---: | --- | ---: |']
        for row in flagged:
            if row['group'] != category:
                continue
            first = (row['operations'] or row['legacy_imports'])[0]['line']
            lines.append(f"| [{row['file']}](../{row['file']}) | {len(row['operations'])} | {', '.join(sorted({item['module'] for item in row['legacy_imports']})) or '—'} | {first} |")
        lines.append('')
    if errors:
        lines += ['## Files requiring manual scan', '', *[f"- `{item['file']}`: {item['error']}" for item in errors], '']
    (destination / 'supabase-migration-audit.md').write_text('\n'.join(lines), encoding='utf-8')
    print(json.dumps(summary, indent=2))


if __name__ == '__main__':
    main()
