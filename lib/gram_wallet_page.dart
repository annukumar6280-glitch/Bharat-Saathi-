import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class GramWalletPage extends StatefulWidget {
  final bool english;
  const GramWalletPage({super.key, this.english = false});

  @override
  State<GramWalletPage> createState() => _GramWalletPageState();
}

class _GramWalletPageState extends State<GramWalletPage> {
  final _amountController = TextEditingController(text: '50');
  Timer? _pollTimer;
  bool _loading = true;
  bool _creating = false;
  bool _verifying = false;
  int _balancePaise = 0;
  List<Map<String, dynamic>> _ledger = [];
  Map<String, dynamic>? _payment;
  String? _message;
  bool _messageError = false;

  SupabaseClient get _client => Supabase.instance.client;
  bool get _en => widget.english;

  @override
  void initState() {
    super.initState();
    _loadWallet();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _amountController.dispose();
    super.dispose();
  }

  String _money(int paise) => '₹\${(paise / 100).toStringAsFixed(2)}';

  void _showMessage(String value, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = value;
      _messageError = error;
    });
  }

  Future<void> _loadWallet() async {
    final user = _client.auth.currentUser;
    if (user == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final row = await _client
          .from('commerce_wallets')
          .select('wallet_balance_paise')
          .eq('user_id', user.id)
          .maybeSingle();
      final entries = await _client
          .from('commerce_wallet_ledger')
          .select('id,entry_type,direction,amount_paise,description,created_at,reference_id')
          .eq('user_id', user.id)
          .order('created_at', ascending: false)
          .limit(25);
      if (!mounted) return;
      setState(() {
        _balancePaise = (row?['wallet_balance_paise'] as num?)?.toInt() ?? 0;
        _ledger = List<Map<String, dynamic>>.from(entries);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMessage(
        _en ? 'Wallet could not be loaded. Please retry.' : 'वॉलेट लोड नहीं हुआ। दोबारा कोशिश करें।',
        error: true,
      );
    }
  }

  Future<void> _createPayment() async {
    if (_creating || _payment != null) return;
    final amount = double.tryParse(_amountController.text.trim());
    if (amount == null || !amount.isFinite || amount < 50 || amount > 100000 ||
        (amount * 100 - (amount * 100).round()).abs() > 0.0001) {
      _showMessage(
        _en ? 'Enter an amount of at least ₹50.' : 'कम से कम ₹50 की सही राशि दर्ज करें।',
        error: true,
      );
      return;
    }
    final amountPaise = (amount * 100).round();
    setState(() {
      _creating = true;
      _message = null;
    });
    try {
      final response = await _client.functions.invoke(
        'gram-wallet-payments',
        body: {'action': 'create', 'amountPaise': amountPaise},
      );
      final data = Map<String, dynamic>.from(response.data as Map);
      if (data['success'] != true || data['orderId'] == null) {
        throw Exception(data['error']?.toString() ?? 'Payment QR could not be created');
      }
      if (!mounted) return;
      setState(() {
        _payment = data;
        _creating = false;
        _message = _en
            ? 'Scan the QR and pay the exact amount shown.'
            : 'QR स्कैन करके दिखाई गई सही राशि का भुगतान करें।';
        _messageError = false;
      });
      _startPolling();
    } on FunctionException catch (e) {
      final details = e.details;
      final message = details is Map
          ? details['error']?.toString() ?? 'Payment service error (\${e.status})'
          : 'Payment service error (\${e.status})';
      _showMessage(message, error: true);
    } catch (e) {
      _showMessage(
        _en ? 'Payment could not be started: $e' : 'पेमेंट शुरू नहीं हो पाया: $e',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted && _payment != null) {
        _verifyPayment(automatic: true);
      }
    });
  }

  Future<void> _verifyPayment({bool automatic = false}) async {
    final payment = _payment;
    final orderId = payment?['orderId']?.toString();
    if (orderId == null || orderId.isEmpty || _verifying) return;
    setState(() => _verifying = true);
    try {
      final response = await _client.functions.invoke(
        'gram-wallet-payments',
        body: {'action': 'verify', 'orderId': orderId},
      );
      final data = Map<String, dynamic>.from(response.data as Map);
      final status = data['status']?.toString().toUpperCase() ?? 'PENDING';
      if (status == 'PAID' && data['success'] == true) {
        _pollTimer?.cancel();
        if (!mounted) return;
        setState(() {
          _payment = null;
          _message = _en
              ? 'Payment verified. Wallet credited successfully.'
              : 'पेमेंट सत्यापित हो गया। वॉलेट में रकम जोड़ दी गई है।';
          _messageError = false;
        });
        await _loadWallet();
      } else if (status == 'EXPIRED' || status == 'FAILED') {
        _pollTimer?.cancel();
        if (!mounted) return;
        setState(() {
          _payment = null;
          _message = _en
              ? 'This payment QR expired. Please create a new one.'
              : 'पेमेंट QR की समय-सीमा समाप्त हो गई। नया QR बनाएँ।';
          _messageError = true;
        });
      } else if (!automatic) {
        _showMessage(
          _en ? 'Payment is still pending. We will check again.' : 'पेमेंट अभी Pending है। दोबारा जाँच होगी।',
        );
      }
    } on FunctionException catch (e) {
      if (!automatic) {
        final details = e.details;
        _showMessage(
          details is Map ? details['error']?.toString() ?? 'Verification failed (\${e.status})' : 'Verification failed (\${e.status})',
          error: true,
        );
      }
    } catch (e) {
      if (!automatic) {
        _showMessage(
          _en ? 'Could not verify payment: $e' : 'पेमेंट सत्यापित नहीं हो पाया: $e',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  Future<void> _openPaymentLink() async {
    final raw = _payment?['paymentUrl']?.toString();
    final uri = raw == null ? null : Uri.tryParse(raw);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _showMessage(
        _en ? 'Could not open payment app/link. Scan the QR instead.' : 'पेमेंट लिंक नहीं खुला। QR स्कैन करके भुगतान करें।',
        error: true,
      );
    }
  }

  Future<void> _copyUpiId() async {
    final id = _payment?['upiId']?.toString();
    if (id == null || id.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: id));
    _showMessage(_en ? 'UPI ID copied.' : 'UPI ID कॉपी हो गई।');
  }

  void _cancelPaymentView() {
    _pollTimer?.cancel();
    setState(() {
      _payment = null;
      _message = _en
          ? 'Payment screen closed. If you already paid, reopen wallet and check the transaction.'
          : 'पेमेंट स्क्रीन बंद हुई। यदि भुगतान कर चुके हैं, तो वॉलेट खोलकर स्थिति जाँचें।';
      _messageError = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = _client.auth.currentUser;
    return Scaffold(
      appBar: AppBar(
        title: Text(_en ? 'Rupee Wallet' : 'रुपये वाला वॉलेट'),
        actions: [
          IconButton(
            tooltip: _en ? 'Refresh' : 'रिफ्रेश',
            onPressed: _loadWallet,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: user == null
          ? Center(child: Text(_en ? 'Please sign in first.' : 'पहले लॉगिन करें।'))
          : _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _loadWallet,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _balanceCard(),
                      const SizedBox(height: 16),
                      if (_payment == null) _rechargeCard() else _paymentCard(),
                      if (_message != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: _messageError ? const Color(0xFFFFEEEE) : const Color(0xFFE9F7EF),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            _message!,
                            style: TextStyle(
                              color: _messageError ? const Color(0xFFB42318) : const Color(0xFF187347),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 22),
                      Text(
                        _en ? 'Wallet activity' : 'वॉलेट का हिसाब',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF25205C)),
                      ),
                      const SizedBox(height: 8),
                      if (_ledger.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 22),
                          child: Text(_en ? 'No wallet transactions yet.' : 'अभी वॉलेट में कोई लेन-देन नहीं है।'),
                        ),
                      ..._ledger.map(_ledgerTile),
                      const SizedBox(height: 16),
                      Text(
                        _en
                            ? 'Wallet credit happens only after server-side payment verification. Minimum top-up ₹50.'
                            : 'रकम केवल सर्वर पर पेमेंट सत्यापन के बाद जुड़ेगी। न्यूनतम रिचार्ज ₹50 है।',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF68708F)),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _balanceCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF30245F), Color(0xFF6550B8)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x332F245F), blurRadius: 18, offset: Offset(0, 8))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_en ? 'Available balance' : 'उपलब्ध बैलेंस', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(_money(_balancePaise), style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Text(
            _en ? 'Use for AI posters, videos and premium features' : 'AI पोस्टर, वीडियो और प्रीमियम सुविधाओं में उपयोग करें',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _rechargeCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_en ? 'Add money' : 'वॉलेट में पैसे जोड़ें', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF25205C))),
            const SizedBox(height: 6),
            Text(_en ? 'Minimum recharge ₹50' : 'न्यूनतम रिचार्ज ₹50', style: const TextStyle(color: Color(0xFF68708F), fontSize: 12)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [50, 100, 200, 500].map((v) => ActionChip(
                label: Text('₹$v'),
                onPressed: _creating ? null : () => setState(() => _amountController.text = '$v'),
              )).toList(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
              decoration: InputDecoration(
                labelText: _en ? 'Amount (₹)' : 'रिचार्ज राशि (₹)',
                prefixIcon: const Icon(Icons.currency_rupee),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _creating ? null : _createPayment,
                icon: _creating
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.qr_code_2),
                label: Text(_creating ? (_en ? 'Creating QR...' : 'QR बन रहा है...') : (_en ? 'Continue to UPI payment' : 'UPI से रिचार्ज करें')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _paymentCard() {
    final payment = _payment!;
    final qrUrl = payment['qrUrl']?.toString();
    final orderId = payment['orderId']?.toString() ?? '';
    final amount = (payment['amountPaise'] as num?)?.toInt() ?? 0;
    final upiId = payment['upiId']?.toString() ?? '';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(_en ? 'Complete your UPI payment' : 'UPI पेमेंट पूरा करें', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF25205C))),
            const SizedBox(height: 8),
            Text(_money(amount), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: Color(0xFF16864B))),
            const SizedBox(height: 12),
            if (qrUrl != null && qrUrl.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: Colors.white, border: Border.all(color: const Color(0xFFE5E9F2)), borderRadius: BorderRadius.circular(16)),
                child: Image.network(
                  qrUrl,
                  width: 220,
                  height: 220,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => SizedBox(
                    width: 220,
                    height: 220,
                    child: Center(child: Text(_en ? 'QR image unavailable. Use the payment link.' : 'QR इमेज उपलब्ध नहीं। पेमेंट लिंक खोलें।', textAlign: TextAlign.center)),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (upiId.isNotEmpty)
              SelectableText('UPI ID: $upiId', textAlign: TextAlign.center),
            if (upiId.isNotEmpty)
              TextButton.icon(onPressed: _copyUpiId, icon: const Icon(Icons.copy), label: Text(_en ? 'Copy UPI ID' : 'UPI ID कॉपी करें')),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _openPaymentLink,
                icon: const Icon(Icons.open_in_new),
                label: Text(_en ? 'Open UPI payment app' : 'UPI पेमेंट ऐप खोलें'),
              ),
            ),
            const SizedBox(height: 8),
            Text(_en ? 'Order ID: $orderId' : 'ऑर्डर ID: $orderId', style: const TextStyle(fontSize: 10, color: Color(0xFF68708F))),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _verifying ? null : () => _verifyPayment(),
                icon: _verifying
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.verified_outlined),
                label: Text(_verifying ? (_en ? 'Checking...' : 'जाँच हो रही है...') : (_en ? 'I have paid – verify' : 'भुगतान कर दिया – जाँचें')),
              ),
            ),
            TextButton(onPressed: _cancelPaymentView, child: Text(_en ? 'Close payment screen' : 'पेमेंट स्क्रीन बंद करें')),
          ],
        ),
      ),
    );
  }

  Widget _ledgerTile(Map<String, dynamic> row) {
    final credit = row['direction'] == 'credit';
    final paise = (row['amount_paise'] as num?)?.toInt() ?? 0;
    final created = DateTime.tryParse(row['created_at']?.toString() ?? '');
    final label = row['description']?.toString().trim().isNotEmpty == true
        ? row['description'].toString()
        : row['entry_type']?.toString() ?? 'Wallet transaction';
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: credit ? const Color(0xFFE5F5EB) : const Color(0xFFFFE8E8),
          child: Icon(credit ? Icons.add : Icons.remove, color: credit ? const Color(0xFF16864B) : const Color(0xFFB42318)),
        ),
        title: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(created == null ? '' : created.toLocal().toString().substring(0, 16)),
        trailing: Text(
          '\${credit ? '+' : '−'}\${_money(paise)}',
          style: TextStyle(fontWeight: FontWeight.w900, color: credit ? const Color(0xFF16864B) : const Color(0xFFB42318)),
        ),
      ),
    );
  }
}
