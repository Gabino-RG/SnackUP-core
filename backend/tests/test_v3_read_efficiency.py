"""Keep exact pagination while avoiding redundant first-page count queries."""
from contextlib import contextmanager

import pytest
from sqlalchemy import event, select

from snackup.identity_models import User
from snackup.operation_models import Business, Product
from snackup.v3_operations import _page_rows


@contextmanager
def select_count(engine):
    statements = []

    def observe(connection, cursor, statement, parameters, context, executemany):
        if statement.lstrip().upper().startswith('SELECT'):
            statements.append(statement)

    event.listen(engine, 'before_cursor_execute', observe)
    try:
        yield statements
    finally:
        event.remove(engine, 'before_cursor_execute', observe)


@pytest.mark.parametrize(('page', 'limit', 'empty', 'expected_ids', 'total', 'queries'), [
    (1, 10, False, ['product-1', 'product-2', 'product-3', 'product-4', 'product-5'], 5, 1),
    (1, 5, False, ['product-1', 'product-2', 'product-3', 'product-4', 'product-5'], 5, 2),
    (1, 3, False, ['product-1', 'product-2', 'product-3'], 5, 2),
    (2, 3, False, ['product-4', 'product-5'], 5, 2),
    (3, 3, False, [], 5, 2),
    (1, 10, True, [], 0, 1),
    (2, 10, True, [], 0, 2),
])
def test_page_rows_keeps_exact_filtered_totals(app, page, limit, empty, expected_ids, total, queries):
    with app.state.db.sessions.begin() as db:
        db.add_all([Product(id=f'product-{i}', business_id='business-1', name=f'Product {i}',
                            category='Comida', price='10.00', stock=10) for i in range(2, 6)])
        db.add(Product(id='deleted', business_id='business-1', name='Deleted', category='Comida',
                       price='10.00', stock=10, is_deleted=True))
        db.add(Product(id='other-business', business_id='business-2', name='Other business',
                       category='Comida', price='10.00', stock=10))
    statement = select(Product).where(Product.business_id == 'business-1', Product.is_deleted.is_(False))
    if empty:
        statement = statement.where(Product.name == 'No matching product')
    with app.state.db.sessions() as db, select_count(app.state.db.engine) as statements:
        rows, pagination = _page_rows(db, statement.order_by(Product.id), page, limit)
        assert [row.id for row in rows] == expected_ids
        assert pagination == {'page': page, 'limit': limit, 'total': total,
                              'totalPages': (total + limit - 1) // limit}
    assert len(statements) == queries


def test_partial_catalog_page_retains_fresh_authorization_and_business_scope(app, client, tokens):
    with app.state.db.sessions.begin() as db:
        db.add(Product(id='other-business', business_id='business-2', name='Other business',
                       category='Comida', price='10.00', stock=10))
    with select_count(app.state.db.engine) as statements:
        response = client.get('/api/v1/businesses/business-1/products?limit=20', headers=tokens['operator'])
    assert response.status_code == 200
    assert [row['id'] for row in response.json()['data']] == ['product-1']
    assert response.json()['pagination']['total'] == 1
    # Fresh joined auth, authorized business, page rows, live product ratings.
    assert len(statements) == 4
    assert client.get('/api/v1/businesses/business-2/products', headers=tokens['operator']).status_code == 403
    with app.state.db.sessions.begin() as db:
        db.get(User, 'operator').is_active = False
    assert client.get('/api/v1/businesses/business-1/products', headers=tokens['operator']).status_code == 403


def test_empty_active_orders_page_still_checks_live_identity(app, client, tokens):
    with select_count(app.state.db.engine) as statements:
        response = client.get('/api/v1/users/me/orders/active?limit=20', headers=tokens['student'])
    assert response.status_code == 200
    assert response.json() == {'data': [], 'pagination': {'page': 1, 'limit': 20, 'total': 0, 'totalPages': 0}}
    assert len(statements) == 2  # Live auth + the empty order page.


@pytest.mark.parametrize('distinct', [False, True])
def test_inferred_total_counts_sql_rows_without_implicit_orm_deduplication(app, distinct):
    with app.state.db.sessions.begin() as db:
        db.add(Product(id='second', business_id='business-1', name='Second product',
                       category='Comida', price='10.00', stock=None))
    statement = select(Business).join(Product, Product.business_id == Business.id).order_by(Business.id)
    if distinct:
        statement = statement.distinct()
    with app.state.db.sessions() as db, select_count(app.state.db.engine) as statements:
        rows, pagination = _page_rows(db, statement, 1, 20)
        assert [row.id for row in rows] == ['business-1'] * (1 if distinct else 2)
        assert pagination['total'] == (1 if distinct else 2)
    assert len(statements) == 1


def test_inferred_total_keeps_null_and_zero_scalar_rows(app):
    with app.state.db.sessions.begin() as db:
        db.get(Product, 'product-1').stock = 0
        db.get(Product, 'product-1').is_available = False
        db.add(Product(id='second', business_id='business-1', name='Second product',
                       category='Comida', price='10.00', stock=None))
    with app.state.db.sessions() as db:
        rows, pagination = _page_rows(db, select(Product.stock).order_by(Product.id), 1, 20)
    assert rows == [0, None]
    assert pagination['total'] == 2
