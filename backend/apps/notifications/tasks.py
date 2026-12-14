from celery import shared_task


@shared_task(ignore_result=True)
def send_push(user_id: int, title: str, body: str, data: dict | None = None):
    from .services import send_to_user

    send_to_user(user_id, title, body, data)
