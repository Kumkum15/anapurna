import 'dart:async';

import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../../core/theme/app_theme.dart';

sealed class CheckoutResult {
  const CheckoutResult();
}

class CheckoutSuccess extends CheckoutResult {
  final String orderId;
  final String paymentId;
  final String signature;
  const CheckoutSuccess(this.orderId, this.paymentId, this.signature);
}

class CheckoutFailed extends CheckoutResult {
  final String message;
  final bool cancelledByUser;
  const CheckoutFailed(this.message, {this.cancelledByUser = false});
}

/// Opens Razorpay Checkout (UPI / cards / netbanking / wallets) and waits for the result.
/// [options] is the `razorpay` object returned by the backend.
Future<CheckoutResult> openRazorpayCheckout(Map<String, dynamic> options) {
  final razorpay = Razorpay();
  final done = Completer<CheckoutResult>();

  void finish(CheckoutResult r) {
    if (!done.isCompleted) done.complete(r);
    razorpay.clear();
  }

  razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) {
    if (r.orderId == null || r.paymentId == null || r.signature == null) {
      finish(const CheckoutFailed('Payment response was incomplete. If money was deducted, it will be confirmed automatically.'));
    } else {
      finish(CheckoutSuccess(r.orderId!, r.paymentId!, r.signature!));
    }
  });
  razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse r) {
    final cancelled = r.code == Razorpay.PAYMENT_CANCELLED;
    finish(CheckoutFailed(
      cancelled ? 'Payment cancelled.' : (r.message?.isNotEmpty == true ? r.message! : 'Payment failed.'),
      cancelledByUser: cancelled,
    ));
  });
  razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, (ExternalWalletResponse r) {
    finish(CheckoutFailed('Paying with ${r.walletName ?? 'an external wallet'} is not supported. Please choose UPI or card.'));
  });

  final prefill = (options['prefill'] as Map?)?.cast<String, dynamic>() ?? const {};
  razorpay.open({
    'key': options['key'],
    'order_id': options['razorpay_order_id'],
    'amount': options['amount'],
    'currency': options['currency'] ?? 'INR',
    'name': options['name'] ?? 'Anapurna Pure Veg',
    'description': options['description'] ?? '',
    'prefill': {
      'contact': prefill['contact'] ?? '',
      if ((prefill['email'] as String?)?.isNotEmpty == true) 'email': prefill['email'],
      if ((prefill['name'] as String?)?.isNotEmpty == true) 'name': prefill['name'],
    },
    'theme': {'color': '#${AppColors.green.toARGB32().toRadixString(16).substring(2).toUpperCase()}'},
    'timeout': 600, // seconds; the order itself expires after 15 minutes
    'retry': {'enabled': true, 'max_count': 2},
  });
  return done.future;
}
