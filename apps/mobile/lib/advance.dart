part of 'dashboard.dart';

/// A paid or dispensed transaction always goes through the normal billing flow.
/// This step reserves a maximum amount for one vehicle with customer consent.
extension _AdvanceActions on _DashboardState {
  Future<void> preapprove(Json account) async {
    final station = data['stationId'];
    if (role != 'CUSTOMER') return;
    if (products.isEmpty) {
      toast(t('No fuel available.', 'ఇంధనం అందుబాటులో లేదు.'));
      return;
    }
    final candidates = {
      'self': t('Myself', 'నా కోసం'),
      for (final d in items('drivers'))
        if (d['customerId'] == account['id'] && d['active'] == true)
          d['id'] as String: d['name'] as String,
    };
    final available = account['available'] as int;
    final values = await ask(
      t('Approve a future fill', 'ముందుగా ఇంధనానికి అనుమతి'),
      [
        Field(
          'driverId',
          t('Who will collect fuel?', 'ఇంధనం ఎవరు తీసుకుంటారు?'),
          options: candidates,
          initial: candidates.length == 1 ? 'self' : '',
        ),
        fuelField(products, products.length == 1 ? products.first['id'] : ''),
        Field('vehicle', t('Vehicle registration', 'వాహన సంఖ్య')),
        Field('amount', t('Maximum ₹', 'గరిష్ఠ మొత్తం ₹'), digits: 2, min: 1),
        Field(
          'minutes',
          t('Valid for (minutes)', 'వ్యవధి (నిమిషాలు)'),
          digits: 0,
          initial: '60',
          min: 15,
        ),
      ],
      note: t(
        'Available ${money(available)}. Reserve one fill for 15–1,440 minutes. Only the actual bill is charged.',
        'అందుబాటులో ${money(available)}. 15–1,440 నిమిషాల వరకు ఒకసారి ఇంధనం తీసుకునేందుకు అనుమతి. అసలు బిల్లు మాత్రమే బాకీకి చేరుతుంది.',
      ),
      check: (v) {
        if (v['amount'] > available) {
          return t(
            'This exceeds available credit.',
            'అందుబాటులో ఉన్న అరువు మించిపోయింది.',
          );
        }
        if (v['minutes'] > 1440) {
          return t('Use 15–1,440 minutes.', '15–1,440 నిమిషాలు ఎంచుకోండి.');
        }
        return null;
      },
    );
    if (values == null ||
        !mounted ||
        station != data['stationId'] ||
        role != 'CUSTOMER') {
      return;
    }
    final p = product(values['productId']);
    if (p == null) return;
    final name = candidates[values['driverId']];
    final summary =
        '$name · ${values['vehicle']}\n${nozzleText(p)}\n${money(values['amount'])} · ${values['minutes']} ${t('minutes', 'నిమిషాలు')}';
    if (!await confirm(
          t('Approve this fill in advance?', 'ముందుగా ఈ అనుమతి ఇవ్వాలా?'),
          summary,
        ) ||
        !mounted ||
        station != data['stationId'] ||
        role != 'CUSTOMER') {
      return;
    }
    final result = await run('preapprove', {
      ...values,
      'driverId': values['driverId'] == 'self' ? null : values['driverId'],
    });
    if (result == null ||
        !mounted ||
        station != data['stationId'] ||
        role != 'CUSTOMER') {
      return;
    }
    go('fills');
    final code = result['code'] as String?;
    final request = items(
      'requests',
    ).where((r) => r['id'] == result['id']).firstOrNull;
    await stationDialog<void>(
      context: context,
      expiresIn: request == null ? null : timeLeft(request, widget.now()),
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(t('Fill approved', 'అనుమతి ఇచ్చారు')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(summary),
            if (request != null)
              Text('${t('Expires', 'గడువు')} ${localTime(request['expires'])}'),
            const SizedBox(height: 12),
            if (code != null) ...[
              Text(t('One-time code', 'ఒక్కసారి వాడే కోడ్')),
              SelectableText(
                code,
                style: Theme.of(
                  ctx,
                ).textTheme.titleMedium?.copyWith(letterSpacing: 1.2),
              ),
              const SizedBox(height: 12),
              Text(
                t(
                  'Use the assigned QR, or bring the account phone number and this code. Save it privately now. It will not be shown again.',
                  'సంబంధిత QR చూపించండి లేదా ఖాతా ఫోన్ నంబర్‌తో ఈ కోడ్ ఇవ్వండి. ఇప్పుడే గోప్యంగా భద్రపరచండి. మళ్లీ కనిపించదు.',
                ),
              ),
            ] else
              Text(
                t(
                  'Already approved. If you lost the code, use the QR or cancel this approval and create another.',
                  'ఇప్పటికే అనుమతి ఇచ్చారు. కోడ్ పోతే QR వాడండి లేదా ఈ అనుమతి రద్దు చేసి కొత్తది ఇవ్వండి.',
                ),
              ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('Done', 'పూర్తయింది')),
          ),
        ],
      ),
    );
  }

  Future<void> cancelAdvance(Json r) async {
    if (role == 'CUSTOMER' &&
        await confirm(
          t('Cancel this approval?', 'ఈ అనుమతి రద్దు చేయాలా?'),
          details(r),
          request: r,
        )) {
      await run('cancel_advance', {'id': r['id']});
    }
  }

  Future<void> findAdvance() async {
    final station = data['stationId'];
    if (!staff) return;
    if (role == 'ATTENDANT' && ownShift == null) {
      toast(t('Open your shift first.', 'ముందుగా షిఫ్ట్ ప్రారంభించండి.'));
      return;
    }
    final proof = await ask(
      t('Find a preapproved fill', 'ముందస్తు అనుమతి వెతకండి'),
      [
        Field('phone', t('Customer phone', 'ఖాతాదారు ఫోన్')),
        Field('code', t('One-time code', 'ఒక్కసారి వాడే కోడ్')),
      ],
      note: t(
        'No phone at the pump? Enter the registered customer number and the code saved when they approved. A phone number alone cannot authorize credit.',
        'వద్ద ఫోన్ లేదా? ఖాతాదారు ఫోన్ నంబర్, వారు ముందుగా భద్రపరచిన కోడ్ ఇవ్వండి. ఫోన్ నంబర్ మాత్రమే అరువుకు సరిపోదు.',
      ),
      check: (v) => advanceCode(v['code']) == null
          ? t(
              'Enter all 16 characters of the code.',
              'కోడ్‌లోని 16 అక్షరాలు నమోదు చేయండి.',
            )
          : null,
    );
    if (proof == null || !mounted || station != data['stationId'] || !staff) {
      return;
    }
    proof['code'] = advanceCode(proof['code']);
    final match = await run('find_advance', proof);
    if (match == null || !mounted || station != data['stationId'] || !staff) {
      return;
    }
    await useAdvance(match, proof);
  }

  /// True only when the staff member explicitly chooses the ordinary QR request.
  Future<bool> useAdvance(Json found, Json proof) async {
    final station = data['stationId'];
    final offers = rows(found, 'advances')
        .where((r) => r['status'] == 'APPROVED' && !isExpired(r, widget.now()))
        .toList();
    final viaQr = proof.containsKey('token');
    if (!staff) return false;
    if (offers.isEmpty) {
      if (!viaQr) {
        toast(t('No matching active approval.', 'సరిపడే అనుమతి లేదు.'));
      }
      return viaQr;
    }
    if (role == 'ATTENDANT' && ownShift == null) {
      toast(t('Open your shift first.', 'ముందుగా షిఫ్ట్ ప్రారంభించండి.'));
      return false;
    }
    final selected = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(t('Preapproved fills', 'ముందస్తు అనుమతులు')),
        children: [
          for (final r in offers)
            ListTile(
              leading: const Icon(Icons.verified_outlined),
              title: Text(
                "${money(r['amount'])} · ${product(r['productId'])?['nozzle'] ?? ''} · ${fuel(r)}",
              ),
              subtitle: Text(
                "${details(r)}\n${t('Expires', 'గడువు')} ${localTime(r['expires'])}",
              ),
              onTap: () => Navigator.pop(ctx, r['id']),
            ),
          if (viaQr)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'new'),
              child: Text(t('Request another fill', 'మరో అనుమతి అడగండి')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('Cancel', 'రద్దు')),
          ),
        ],
      ),
    );
    if (selected == null ||
        !mounted ||
        station != data['stationId'] ||
        !staff) {
      return false;
    }
    if (selected == 'new') return viaQr;
    final r = offers.firstWhere((v) => v['id'] == selected);
    final p = product(r['productId']);
    if (p == null || ownShift != null && p['nozzle'] != ownShift!['nozzle']) {
      toast(
        t(
          'Use the approved nozzle for this fill.',
          'ఈ అనుమతికి నిర్ణయించిన నాజిల్ వాడండి.',
        ),
      );
      return false;
    }
    if (isExpired(r, widget.now())) {
      toast(t('Approval expired.', 'అనుమతి గడువు ముగిసింది.'));
      return false;
    }
    final typed = await collect(
      context,
      t('Verify the vehicle', 'వాహనం తనిఖీ చేయండి'),
      [Field('vehicle', t('Vehicle registration', 'వాహన సంఖ్య'))],
      te,
      expiresIn: timeLeft(r, widget.now()),
      note: t(
        'Enter the plate on the vehicle at nozzle ${p['nozzle']}. It must match the approved registration exactly.',
        '${p['nozzle']} నాజిల్ వద్ద వాహనంపై ఉన్న సంఖ్య నమోదు చేయండి. అనుమతిలో ఉన్నట్లే ఉండాలి.',
      ),
      check: (v) => v['vehicle'] == r['vehicle']
          ? null
          : t(
              'Vehicle does not match this approval.',
              'ఈ వాహనం అనుమతితో సరిపోలలేదు.',
            ),
    );
    if (typed == null || !mounted || station != data['stationId'] || !staff) {
      return false;
    }
    if (!await confirm(
          t('Start this preapproved fill?', 'ముందస్తు అనుమతితో ఇంధనం ఇవ్వాలా?'),
          details(r),
          request: r,
        ) ||
        !mounted ||
        station != data['stationId'] ||
        !staff) {
      return false;
    }
    final res = await run('redeem', {'id': r['id'], ...typed, ...proof});
    if (res != null && mounted && station == data['stationId'] && staff) {
      go('fills');
      final active = items('requests')
          .where(
            (q) =>
                q['id'] == r['id'] &&
                q['mine'] == true &&
                q['status'] == 'DISPENSING',
          )
          .firstOrNull;
      if (active != null) sale(request: active);
    }
    return false;
  }
}
