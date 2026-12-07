"""Owner-only review state survives reopening without changing business ratings."""
from sqlalchemy import event

import pytest

from test_v3_contract import CONTRACT, assert_response, buy
from test_v3_reviews_media import completed_order


pytestmark = pytest.mark.v3


def detail(client, tokens, order, identity='student'):
    response = client.get('/api/v1/orders/' + order['id'], headers=tokens[identity])
    assert response.status_code == 200
    return assert_response('get', '/api/v1/orders/{id}', response)


def test_owner_detail_tracks_product_reviews_after_reopening_without_rating_business(client, tokens):
    order = completed_order(client, tokens)
    assert detail(client, tokens, order)['reviewedProductIds'] == []
    response = client.post('/api/v1/orders/' + order['id'] + '/reviews', headers=tokens['student'],
                           json={'reviews': [{'productId': 'product-1', 'rating': 0, 'comment': 'Platillo'}]})
    assert response.status_code == 201
    assert_response('post', '/api/v1/orders/{id}/reviews', response)
    for _ in range(2):
        reopened = detail(client, tokens, order)
        assert reopened['reviewedProductIds'] == ['product-1']
        assert reopened['isRated'] is False
    business = client.get('/api/v1/businesses/business-1', headers=tokens['student']).json()
    assert business['totalRatings'] == 0
    admin = client.get('/api/legacy/v1/admin/reviews', headers=tokens['admin']).json()
    assert admin['data'] == []


def test_reviewed_products_are_scoped_to_the_order_and_independent_of_business_rating(client, tokens):
    first = completed_order(client, tokens)
    second = completed_order(client, tokens)
    assert client.post('/api/v1/orders/' + first['id'] + '/reviews', headers=tokens['student'],
                       json={'reviews': [{'productId': 'product-1', 'rating': 5}]}).status_code == 201
    assert client.post('/api/v1/orders/' + second['id'] + '/rating', headers=tokens['student'],
                       json={'rating': 4}).status_code == 201
    assert detail(client, tokens, first)['reviewedProductIds'] == ['product-1']
    other_order = detail(client, tokens, second)
    assert other_order['reviewedProductIds'] == []
    assert other_order['isRated'] is True


def test_reviewed_products_are_private_and_not_synthesized_for_other_routes(client, tokens):
    pending = buy(client, tokens['student'])
    assert 'reviewedProductIds' not in pending
    assert detail(client, tokens, pending)['reviewedProductIds'] == []
    assert 'reviewedProductIds' not in detail(client, tokens, pending, 'operator')
    for identity in ('other-student', 'other-operator', 'admin'):
        response = client.get('/api/v1/orders/' + pending['id'], headers=tokens[identity])
        assert response.status_code in {403, 404}
        assert 'reviewedProductIds' not in response.json()
    for route, template, identity in (
        ('/api/v1/users/me/orders/active', '/api/v1/users/me/orders/active', 'student'),
        ('/api/v1/businesses/business-1/orders/active', '/api/v1/businesses/{id}/orders/active', 'operator'),
    ):
        response = client.get(route, headers=tokens[identity])
        assert response.status_code == 200
        rows = assert_response('get', template, response)['data']
        assert rows and all('reviewedProductIds' not in row for row in rows)


def test_review_state_adds_no_product_review_queries_to_order_lists(client, tokens, app):
    completed = completed_order(client, tokens)
    for _ in range(3):
        buy(client, tokens['student'])
    statements = []

    def observe(connection, cursor, statement, parameters, context, executemany):
        if 'from product_reviews' in statement.lower():
            statements.append(statement)

    engine = app.state.db.engine
    event.listen(engine, 'before_cursor_execute', observe)
    try:
        response = client.get('/api/v1/users/me/orders/active', headers=tokens['student'])
        assert response.status_code == 200 and len(response.json()['data']) == 3
        assert statements == []
        detail(client, tokens, completed, 'operator')
        assert statements == []
        detail(client, tokens, completed)
        assert len(statements) == 1
    finally:
        event.remove(engine, 'before_cursor_execute', observe)


def test_reviewed_products_contract_is_additive_and_owner_detail_only():
    schema = CONTRACT['components']['schemas']['OrderResponse']
    assert 'reviewedProductIds' not in schema['required']
    field = schema['properties']['reviewedProductIds']
    assert field['type'] == 'array' and field['items']['type'] == 'string'
    assert 'owner' in field['description'] and 'omitted' in field['description']
