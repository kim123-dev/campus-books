"""1:1 대화방 가격 제안(네고 카드) 통합 테스트."""

from fastapi.testclient import TestClient


def _setup_conversation(client: TestClient, seller_headers: dict[str, str], buyer_headers: dict[str, str], create_post, price: int = 20000):
    post = create_post(seller_headers, title="운영체제 교재", price=price)
    conv = client.post(f"/posts/{post['id']}/conversations", headers=buyer_headers).json()
    return post, conv


def test_price_offer_propose_accept_and_chat_messages(
    client: TestClient,
    auth_headers: dict[str, str],
    make_auth_headers,
    create_post,
) -> None:
    buyer_headers = make_auth_headers("offer-buyer@campus.ac.kr", "네고구매자")
    _, conv = _setup_conversation(client, auth_headers, buyer_headers, create_post, price=20000)

    # 초기 상태: 구매자는 제안 가능, 판매자는 불가
    buyer_state = client.get(f"/conversations/{conv['id']}/offer", headers=buyer_headers).json()
    assert buyer_state == {"offer": None, "can_propose": True, "original_price": 20000}
    seller_state = client.get(f"/conversations/{conv['id']}/offer", headers=auth_headers).json()
    assert seller_state["can_propose"] is False

    # 판매자 본인 제안 불가(400), 현재가 이상 제안 불가(400)
    assert client.post(f"/conversations/{conv['id']}/offers", json={"offered_price": 15000}, headers=auth_headers).status_code == 400
    assert client.post(f"/conversations/{conv['id']}/offers", json={"offered_price": 20000}, headers=buyer_headers).status_code == 400

    # 구매자 15,000원 제안 → 201 + PENDING
    created = client.post(f"/conversations/{conv['id']}/offers", json={"offered_price": 15000}, headers=buyer_headers)
    assert created.status_code == 201
    offer = created.json()
    assert offer["offered_price"] == 15000
    assert offer["status"] == "PENDING"

    # 대기 중 중복 제안 불가(409)
    assert client.post(f"/conversations/{conv['id']}/offers", json={"offered_price": 14000}, headers=buyer_headers).status_code == 409

    # 구매자는 수락 불가(403), 판매자는 취소 불가(403)
    assert client.post(f"/conversations/{conv['id']}/offers/{offer['id']}/respond", json={"action": "ACCEPT"}, headers=buyer_headers).status_code == 403
    assert client.post(f"/conversations/{conv['id']}/offers/{offer['id']}/respond", json={"action": "CANCEL"}, headers=auth_headers).status_code == 403

    # 판매자 수락 → ACCEPTED + 대화방 안내 메시지 기록
    accepted = client.post(f"/conversations/{conv['id']}/offers/{offer['id']}/respond", json={"action": "ACCEPT"}, headers=auth_headers)
    assert accepted.status_code == 200
    assert accepted.json()["status"] == "ACCEPTED"

    # 이미 처리된 제안 재응답 불가(409)
    assert client.post(f"/conversations/{conv['id']}/offers/{offer['id']}/respond", json={"action": "DECLINE"}, headers=auth_headers).status_code == 409

    messages = client.get(f"/conversations/{conv['id']}/messages", headers=buyer_headers).json()["items"]
    contents = [m["content"] for m in messages]
    assert any("15,000원" in c and "제안" in c for c in contents)
    assert any("수락" in c for c in contents)


def test_price_offer_cancel_decline_and_free_post_rejection(
    client: TestClient,
    auth_headers: dict[str, str],
    make_auth_headers,
    create_post,
) -> None:
    buyer_headers = make_auth_headers("offer-buyer2@campus.ac.kr", "네고구매자2")
    _, conv = _setup_conversation(client, auth_headers, buyer_headers, create_post, price=15000)

    # 1) 제안 후 구매자 취소 → 다시 제안 가능
    first = client.post(f"/conversations/{conv['id']}/offers", json={"offered_price": 10000}, headers=buyer_headers).json()
    canceled = client.post(f"/conversations/{conv['id']}/offers/{first['id']}/respond", json={"action": "CANCEL"}, headers=buyer_headers)
    assert canceled.status_code == 200
    assert canceled.json()["status"] == "CANCELED"

    # 2) 재제안 후 판매자 거절
    second = client.post(f"/conversations/{conv['id']}/offers", json={"offered_price": 12000}, headers=buyer_headers).json()
    declined = client.post(f"/conversations/{conv['id']}/offers/{second['id']}/respond", json={"action": "DECLINE"}, headers=auth_headers)
    assert declined.status_code == 200
    assert declined.json()["status"] == "DECLINED"

    # 3) 무료 나눔(0원) 글에는 가격 제안 불가(400)
    _, free_conv = _setup_conversation(client, auth_headers, buyer_headers, create_post, price=0)
    assert client.post(f"/conversations/{free_conv['id']}/offers", json={"offered_price": 0}, headers=buyer_headers).status_code == 400
