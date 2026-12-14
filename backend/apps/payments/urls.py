from django.urls import path

from .views import RazorpayWebhookView, StartPaymentView, VerifyPaymentView

urlpatterns = [
    path("razorpay/start/", StartPaymentView.as_view(), name="razorpay-start"),
    path("razorpay/verify/", VerifyPaymentView.as_view(), name="razorpay-verify"),
    path("razorpay/webhook/", RazorpayWebhookView.as_view(), name="razorpay-webhook"),
]
