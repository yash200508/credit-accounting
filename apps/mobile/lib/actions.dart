part of 'dashboard.dart';

extension _StationActions on _DashboardState {
  Field price() =>
      Field('rate', t('Rate ₹ / L', 'ధర ₹ / లీ'), digits: 2, min: 1);
  Field nameField() => Field('name', t('Name', 'పేరు'));
  Field phoneField() => Field('phone', t('Phone', 'ఫోన్'));
  Field nozzleField() => Field(
    'nozzle',
    t('Nozzle', 'నాజిల్'),
    options: {for (final p in products) p['nozzle']: nozzleText(p)},
  );
  Field fuelField([List<Json>? list, String initial = '']) => Field(
    'productId',
    t('Fuel and nozzle', 'ఇంధనం, నాజిల్'),
    initial: initial,
    options: {for (final p in list ?? products) p['id']: nozzleText(p)},
  );
  Field methodField([String initial = 'CASH']) => Field(
    'method',
    t('Payment method', 'చెల్లింపు రకం'),
    initial: initial,
    options: {
      for (final m in ['CASH', 'UPI', 'CARD', 'BANK']) m: statusText(m),
    },
  );
  Field refField() => Field(
    'reference',
    t('Digital payment reference', 'డిజిటల్ చెల్లింపు సంఖ్య'),
  );
  String nozzleText(Json p) =>
      "${p['nozzle']} · ${fuelName(p['name'], te)} · ${money(p['rate'])}/L";
  Future<Json?> ask(
    String title,
    List<Field> fields, {
    String? note,
    String? initialError,
    String? Function(Json)? check,
  }) async {
    if (!mounted) return null;
    return collect(
      context,
      title,
      fields,
      te,
      note: note,
      initialError: initialError,
      check: check,
    );
  }

  Future<void> submitForm(
    String action,
    String title,
    List<Field> fields, {
    Json extra = const {},
    String? note,
    String? Function(Json)? check,
  }) async {
    final v = await ask(title, fields, note: note, check: check);
    if (v != null) await run(action, {...v, ...extra});
  }

  void addProduct() =>
      submitForm('product', t('Add product', 'ఉత్పత్తి చేర్చండి'), [
        nameField(),
        Field('nozzle', t('Nozzle', 'నాజిల్')),
        price(),
        Field('stock', t('Opening stock L', 'ప్రారంభ నిల్వ లీ'), digits: 3),
        Field(
          'capacity',
          t('Capacity L (optional)', 'సామర్థ్యం లీ (ఐచ్ఛికం)'),
          digits: 3,
          min: 1,
          required: false,
        ),
      ]);
  void addPerson(String? id) => submitForm(
    id == null ? 'customer' : 'driver',
    id == null
        ? t('Add customer', 'ఖాతా తెరవండి')
        : t('Add driver', 'డ్రైవర్ చేర్చండి'),
    [
      nameField(),
      phoneField(),
      if (id == null)
        Field('limit', t('Credit limit ₹', 'అరువు పరిమితి ₹'), digits: 2)
      else
        ...driverLimitFields(),
    ],
    extra: {'customerId': ?id},
    note: role == 'MANAGER' && id == null
        ? t(
            'Manager limit ${money(data['managerLimit'])}',
            'మేనేజర్ పరిమితి ${money(data['managerLimit'])}',
          )
        : id == null
        ? null
        : limitHelp,
    check: id == null ? null : validateDriverLimits,
  );
  String get limitHelp => t(
    'Leave a field blank for no driver limit. Zero blocks fills. Account credit still applies.',
    'పరిమితి లేకపోతే ఖాళీగా ఉంచండి. సున్నా పెడితే ఇంధనం తీసుకోలేరు. ఖాతా పరిమితి వర్తిస్తుంది.',
  );
  String? validateDriverLimits(Json v) => validDriverLimits(v)
      ? null
      : t(
          'Choose limits up to ₹1,00,00,00,000.',
          'గరిష్ఠ పరిమితి ₹1,00,00,00,000.',
        );
  List<Field> driverLimitFields([Json? driver]) => [
    for (final pair in [
      ('transactionLimit', t('Per fill ₹', 'ఒక్కసారి ₹')),
      ('dailyLimit', t('Daily limit ₹', 'రోజువారీ పరిమితి ₹')),
    ])
      Field(
        pair.$1,
        pair.$2,
        digits: 2,
        required: false,
        initial: driver?[pair.$1] == null ? '' : decimal(driver![pair.$1]),
      ),
  ];
  String driverCap(Json d) {
    String cap(String name) =>
        d[name] == null ? t('No limit', 'పరిమితి లేదు') : money(d[name]);
    return "${t('Per fill', 'ఒక్కసారి')} ${cap('transactionLimit')} · ${t('Daily', 'రోజుకు')} ${cap('dailyLimit')}";
  }

  Future<void> editDriverLimits(Json d) async {
    final v = await ask(
      d['name'],
      driverLimitFields(d),
      note: limitHelp,
      check: validateDriverLimits,
    );
    if (v != null &&
        await confirm(
          t('Save driver limits?', 'డ్రైవర్ పరిమితులు మార్చాలా?'),
          "${d['name']}\n${driverCap(v)}",
        )) {
      await run('driver_limits', {'id': d['id'], ...v});
    }
  }

  Future<void> setAvailable(Json c) async {
    final v = await ask(
      t('Set available credit', 'అందుబాటులో అరువు మార్చు'),
      [
        Field(
          'targetAvailable',
          t('Available credit ₹', 'అందుబాటులో అరువు ₹'),
          digits: 2,
          initial: decimal(c['available']),
        ),
      ],
      note: t(
        'This adjusts the credit limit. Outstanding principal and reserved amounts are preserved.',
        'అరువు పరిమితి మారుతుంది. అసలు బాకీ, నిలిపిన మొత్తం మారవు.',
      ),
      check: (v) => limitForAvailable(c, v['targetAvailable']) > 100000000000
          ? t('Credit limit is too high.', 'అరువు పరిమితి చాలా ఎక్కువ.')
          : null,
    );
    if (v == null || role != 'OWNER') return;
    final limit = limitForAvailable(c, v['targetAvailable']);
    if (await confirm(
      t('Update credit limit?', 'అరువు పరిమితి మార్చాలా?'),
      "${c['name']}\n${money(c['limit'])} → ${money(limit)}",
    )) {
      await run('terms', {
        'customerId': c['id'],
        'limit': limit,
        ...v,
        'rateBps': (c['rateBps'] as num).round(),
        'graceDays': c['graceDays'],
        'dueDays': c['dueDays'],
      });
    }
  }

  Future<void> adjustPrincipal(Json c) async {
    final max = c['principal'] + c['available'];
    final v = await ask(
      t('Adjust outstanding principal', 'అసలు బాకీ సవరించు'),
      [
        Field(
          'principal',
          t('New principal ₹', 'కొత్త అసలు బాకీ ₹'),
          digits: 2,
          initial: decimal(c['principal']),
        ),
        Field(
          'reason',
          t('Reason (5–160 characters)', 'కారణం (5–160 అక్షరాలు)'),
        ),
      ],
      note: t(
        'Use this for a balance correction only. Use Collect to record a payment. This changes available credit and leaves a history entry.',
        'బాకీ సవరణకు మాత్రమే వాడండి. చెల్లింపుకు వసూలు ఎంచుకోండి. ఈ మార్పు అరువును మారుస్తుంది, చరిత్రలో ఉంటుంది.',
      ),
      check: (v) {
        if (v['principal'] == c['principal'] || v['principal'] > max) {
          return t(
            'Enter a different amount up to ${money(max)}.',
            '${money(max)} వరకు వేరే మొత్తం నమోదు చేయండి.',
          );
        }
        final length = (v['reason'] as String).runes.length;
        return length < 5 || length > 160
            ? t(
                'Use 5–160 characters for the reason.',
                'కారణం 5–160 అక్షరాల్లో రాయండి.',
              )
            : null;
      },
    );
    if (v == null || role != 'OWNER') return;
    if (await confirm(
      t('Record this correction?', 'ఈ సవరణ నమోదు చేయాలా?'),
      "${c['name']}\n${money(c['principal'])} → ${money(v['principal'])}\n${v['reason']}\n${t('No collection is recorded.', 'చెల్లింపు నమోదు కాదు.')}",
    )) {
      await run('adjust_principal', {
        'customerId': c['id'],
        'expectedPrincipal': c['principal'],
        ...v,
      });
    }
  }

  void terms(Json c) => submitForm(
    'terms',
    c['name'],
    [
      Field(
        'limit',
        t('Limit ₹', 'పరిమితి ₹'),
        initial: decimal(c['limit']),
        digits: 2,
      ),
      Field(
        'rateBps',
        t('Annual interest %', 'వార్షిక వడ్డీ %'),
        digits: 2,
        initial: decimal((c['rateBps'] as num).round()),
      ),
      Field(
        'dueDays',
        t('Due in days', 'గడువు రోజులు'),
        digits: 0,
        initial: "${c['dueDays']}",
      ),
      Field(
        'graceDays',
        t('Grace period (days)', 'మినహాయింపు రోజులు'),
        digits: 0,
        initial: "${c['graceDays']}",
      ),
      Field(
        'blockAfterDays',
        t('Pause after overdue days', 'గడువు దాటిన ఎన్ని రోజులకు అరువు ఆపాలి'),
        initial: c['blockAfterDays']?.toString() ?? '',
        required: false,
        digits: 0,
      ),
      Field(
        'overdueReminders',
        t('Overdue reminders', 'బకాయి గుర్తుచూపులు'),
        initial: c['overdueReminders'] == false ? 'no' : 'yes',
        options: {
          'yes': t('Weekly with consent', 'అనుమతితో వారానికోసారి'),
          'no': t('Off', 'ఆఫ్'),
        },
      ),
    ],
    extra: {'customerId': c['id']},
    check: (v) {
      if (v['limit'] < c['limit'] - c['available'] ||
          v['limit'] > 100000000000) {
        return t(
          'Allow for outstanding principal and active approvals.',
          'అసలు బాకీ, నిలిపిన మొత్తం కలిపి పరిమితి నిర్ణయించండి.',
        );
      }
      if (v['rateBps'] > 10000 ||
          (v['blockAfterDays'] ?? 0) > 3650 ||
          v['dueDays'] > 3650 ||
          v['graceDays'] > 3650) {
        return t(
          'Use up to 100% interest and 3,650 days.',
          'గరిష్ఠ వడ్డీ 100%, గడువు 3,650 రోజులు.',
        );
      }
      v['overdueReminders'] = v['overdueReminders'] == 'yes';
      return null;
    },
    note: t(
      'Leave pause days blank to keep credit open. Enter 0 to pause on the first overdue day. Interest and grace changes apply tomorrow.',
      'ఆపకూడదంటే ఖాళీగా వదిలేయండి. గడువు దాటిన మొదటి రోజే ఆపాలంటే 0 ఇవ్వండి. వడ్డీ, మినహాయింపు మార్పులు రేపటి నుంచి.',
    ),
  );
  void toggle(Json d) async {
    if (await confirm(
      d['name'],
      d['active']
          ? t(
              'Revoke this driver’s QR and pending fills?',
              'ఈ డ్రైవర్ QR, అభ్యర్థనలను రద్దు చేయాలా?',
            )
          : t('Enable driver?', 'డ్రైవర్‌ను అనుమతించాలా?'),
    )) {
      await run('toggle_driver', {'id': d['id'], 'active': !d['active']});
    }
  }

  Future<void> link() async {
    if (!manager || widget.api.demo) return;
    final station = data['stationId'];
    final roles = [
      'CUSTOMER',
      'DRIVER',
      if (role == 'OWNER') ...['MANAGER', 'ATTENDANT'],
    ];
    final chosen = await ask(
      t('Link verified phone', 'ధృవీకరించిన ఫోన్ జతచేయండి'),
      [
        Field(
          'role',
          t('Role', 'పాత్ర'),
          options: {for (final r in roles) r: roleText(r)},
        ),
        phoneField(),
      ],
      note: t(
        'Ask the user to verify their phone first. For a customer or driver, use the number on their existing record.',
        'ముందుగా ఫోన్ నంబర్‌ను ధృవీకరించమని అడగండి. ఖాతాదారు లేదా డ్రైవర్‌కు వారి రికార్డులోని నంబర్ వాడండి.',
      ),
    );
    if (chosen == null || !mounted || station != data['stationId']) return;
    final selectedRole = chosen['role'] as String;
    if (canBill(selectedRole)) {
      final named = await ask(roleText(selectedRole), [
        nameField(),
      ], note: chosen['phone']);
      if (named == null) return;
      chosen.addAll(named);
    }
    if (!mounted || station != data['stationId']) return;
    if (await confirm(
          t('Grant station access?', 'స్టేషన్ అనుమతి ఇవ్వాలా?'),
          [
            data['station'],
            roleText(selectedRole),
            chosen['name'],
            chosen['phone'],
          ].whereType<String>().join('\n'),
        ) &&
        manager &&
        station == data['stationId']) {
      await run('link', chosen);
    }
  }

  Future<void> setMemberAccess(Json person) async {
    if (role != 'OWNER') return;
    final station = data['stationId'];
    final active = person['active'] == true;
    final confirmed = await confirm(
      active
          ? t('Pause access?', 'అనుమతి నిలిపివేయాలా?')
          : t('Restore access?', 'అనుమతి పునరుద్ధరించాలా?'),
      [
        data['station'],
        person['name'],
        memberDetail(person),
        active
            ? t(
                'They will lose station access. Their unused approvals, pending requests and QR codes will be cancelled.',
                'స్టేషన్ ప్రవేశం ఆగుతుంది. ఉపయోగించని అనుమతులు, పెండింగ్ అభ్యర్థనలు, QR కోడ్‌లు రద్దవుతాయి.',
              )
            : t(
                'They can use this station again with the same role. Cancelled approvals and QR codes stay cancelled.',
                'వారు మళ్లీ అదే పాత్రతో ఈ స్టేషన్‌ను ఉపయోగించవచ్చు. రద్దైన అనుమతులు, QR కోడ్‌లు తిరిగి పనిచేయవు.',
              ),
      ].join('\n'),
    );
    if (confirmed &&
        mounted &&
        role == 'OWNER' &&
        data['stationId'] == station) {
      await run('set_access', {'id': person['id'], 'active': !active});
    }
  }

  void openShift() =>
      submitForm('open_shift', t('Open shift', 'షిఫ్ట్ ప్రారంభించండి'), [
        nozzleField(),
        Field('opening', t('Opening meter L', 'ప్రారంభ మీటర్ లీ'), digits: 3),
        Field('float', t('Opening cash ₹', 'ప్రారంభ నగదు ₹'), digits: 2),
      ]);
  void closeShift(Json s) => submitForm(
    'close_shift',
    t('Submit handover', 'షిఫ్ట్ సమర్పించండి'),
    [
      Field(
        'closing',
        t('Closing meter L', 'ముగింపు మీటర్ లీ'),
        digits: 3,
        min: s['opening'],
      ),
      Field('cash', t('Counted cash ₹', 'లెక్కించిన నగదు ₹'), digits: 2),
    ],
    extra: {'id': s['id']},
    note: t(
      'Pending and unstarted approvals will be cancelled.',
      'ప్రారంభించని అనుమతులు రద్దవుతాయి.',
    ),
  );
  void verify(Json s) async {
    if (await confirm(
      t('Verify and close shift?', 'షిఫ్ట్ ముగించాలా?'),
      "${s['staff']} · ${s['nozzle']}\n${money(s['cash'])} / ${money(s['expectedCash'])}\n${litres(s['closing'])} / ${litres(s['expectedMeter'])}",
    )) {
      await run('verify_shift', {'id': s['id']});
    }
  }

  Future<void> supplierEntry(String kind) async {
    final purchase = kind == 'PURCHASE';
    final station = data['stationId'];
    Json? draft;
    String? warning;
    while (mounted && manager && data['stationId'] == station) {
      final suppliers = items('suppliers');
      final options = <String, String>{
        for (final s in suppliers)
          if (s['due'] > 0) s['name']: "${money(s['due'])} · ${s['name']}",
      };
      if (!purchase && options.isEmpty) {
        toast(t('No supplier balance is due.', 'సరఫరాదారులకు బాకీ లేదు.'));
        return;
      }
      final v = await ask(
        statusText(kind),
        [
          Field(
            'label',
            purchase
                ? t('Supplier name', 'సరఫరాదారు పేరు')
                : t('Balance · Supplier', 'బాకీ · సరఫరాదారు'),
            options: purchase ? null : options,
            initial:
                draft?['label'] ??
                (!purchase && options.length == 1 ? options.keys.single : ''),
          ),
          Field(
            'amount',
            t('Amount ₹', 'మొత్తం ₹'),
            digits: 2,
            min: 1,
            initial: draft == null ? '' : decimal(draft['amount']),
          ),
          if (purchase) ...[
            fuelField(products, draft?['productId'] ?? ''),
            Field(
              'volume',
              t('Quantity L', 'పరిమాణం లీ'),
              digits: 3,
              min: 1,
              initial: draft == null ? '' : decimal(draft['volume'], 3),
            ),
          ] else
            methodField(draft?['method'] ?? 'CASH'),
        ],
        initialError: warning,
        check: (values) {
          if (purchase) {
            final p = product(values['productId']);
            if (p == null) {
              return t('Product unavailable.', 'ఉత్పత్తి అందుబాటులో లేదు.');
            }
            final room = freeCapacity(p);
            if (values['volume'] > room) {
              return SupplierIssue.capacity.message(te, room);
            }
          } else {
            final due = supplierDue(suppliers, values['label']);
            if (values['amount'] > due) {
              return SupplierIssue.overpayment.message(te, due);
            }
          }
          return null;
        },
      );
      if (v == null || !mounted || !manager || data['stationId'] != station) {
        return;
      }
      final details = [
        "${v['label']} · ${money(v['amount'])}",
        if (purchase)
          "${product(v['productId'])?['nozzle']} · ${litres(v['volume'])}"
        else
          statusText(v['method']),
        "${t('Balance after entry', 'నమోదు తర్వాత బాకీ')} ${money(supplierDue(suppliers, v['label']) + (purchase ? 1 : -1) * v['amount'])}",
      ];
      if (!await confirm(statusText(kind), details.join('\n')) ||
          !mounted ||
          !manager ||
          data['stationId'] != station) {
        return;
      }
      try {
        await run('entry', {'kind': kind, ...v});
        return;
      } on SupplierIssue catch (issue) {
        if (!mounted || stale || !manager || data['stationId'] != station) {
          return;
        }
        final p = product(v['productId']);
        if (purchase && p == null) {
          toast(t('Product unavailable.', 'ఉత్పత్తి అందుబాటులో లేదు.'));
          return;
        }
        final maximum = purchase
            ? freeCapacity(p!)
            : supplierDue(items('suppliers'), v['label']);
        warning = issue.message(te, maximum);
        draft = v;
      }
    }
  }

  void entry(String kind) async {
    if (kind == 'PURCHASE' || kind == 'SUPPLIER_PAYMENT') {
      await supplierEntry(kind);
      return;
    }
    final paid = kind == 'EXPENSE';
    Json? v;
    if (paid || kind == 'DISPUTE') {
      v = await ask(statusText(kind), [
        Field('label', t('Description', 'వివరాలు')),
        if (paid) Field('amount', t('Amount ₹', 'మొత్తం ₹'), digits: 2, min: 1),
        if (paid) methodField(),
      ]);
      if (v == null) return;
    }
    if (await confirm(
      statusText(kind),
      v == null
          ? data['station']
          : "${v['label']} ${paid ? money(v['amount']) : ''}",
    )) {
      await run('entry', {'kind': kind, ...?v});
    }
  }

  void issue() async {
    if (qrToken == null) {
      if (!await confirm(
        t('Issue a new QR?', 'కొత్త QR జారీ చేయాలా?'),
        t(
          'This replaces your QR and cancels its unstarted requests. Advance approvals stay active.',
          'పాత QR, దాని ప్రారంభించని అభ్యర్థనలు రద్దవుతాయి. ముందస్తు అనుమతులు ఉంటాయి.',
        ),
      )) {
        return;
      }
      final result = await run('issue_qr', {});
      qrToken = result?['token'];
    }
    final token = qrToken;
    if (token == null || !mounted) return;
    final screen = QrScreen(
      token: token,
      te: te,
      station: data['station'],
      name: data['name'] ?? roleText(role),
      driver: role == 'DRIVER',
    );
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
  }

  void revoke() async {
    if (await confirm(
      t('Revoke QR?', 'QR రద్దు చేయాలా?'),
      t(
        'Unstarted requests for this QR will be cancelled. Cancel advance approvals separately.',
        'QRకి సంబంధించిన ప్రారంభించని అభ్యర్థనలు రద్దవుతాయి. ముందస్తు అనుమతులు విడిగా రద్దు చేయండి.',
      ),
    )) {
      qrToken = null;
      await run('revoke_qr', {});
    }
  }

  void decide(Json r, bool yes) async {
    if (await confirm(
      yes
          ? t('Approve one fill?', 'ఒక్కసారి అనుమతించాలా?')
          : t('Decline request?', 'తిరస్కరించాలా?'),
      details(r),
      request: r,
    )) {
      await run('decide', {'id': r['id'], 'approve': yes});
    }
  }

  void start(Json r) async {
    if (await confirm(
      t('Start dispensing?', 'ఇంధనం ఇవ్వాలా?'),
      details(r),
      request: r,
    )) {
      await run('start_fill', {'id': r['id']});
    }
  }

  Future<void> cancelFill(Json r) async {
    final values = await collect(
      context,
      t('Cancel fill', 'అభ్యర్థన రద్దు'),
      [
        Field(
          'label',
          t('Reason (5–200 characters)', 'కారణం (5–200 అక్షరాలు)'),
        ),
      ],
      te,
      expiresIn: timeLeft(r, widget.now()),
      note: t(
        'Only cancel after confirming no fuel was dispensed.',
        'ఇంధనం ఇవ్వలేదని నిర్ధారించాకే రద్దు చేయండి.',
      ),
    );
    if (values != null) await run('cancel_fill', {'id': r['id'], ...values});
  }

  Future<bool> reference(Json data) async {
    if (['CREDIT', 'CASH'].contains(data['method'])) return true;
    final v = await ask(
      t('Verify payment', 'చెల్లింపు తనిఖీ'),
      [refField()],
      note: t(
        'Check the external settlement before recording this payment.',
        'చెల్లింపు అందిందో ముందుగా తనిఖీ చేయండి.',
      ),
    );
    if (v == null) return false;
    data.addAll(v);
    return true;
  }

  void collectPayment(Json c) async {
    Json? draft;
    String? warning;
    while (mounted) {
      if (c['principal'] == 0 && c['interest'] == 0) {
        toast(RepaymentIssue.nothingDue.message(te));
        return;
      }
      final v = await ask(
        t('Collect payment', 'వసూలు'),
        [
          Field(
            'principal',
            t('Principal ₹', 'అసలు ₹'),
            digits: 2,
            initial: draft == null ? '0' : decimal(draft['principal']),
          ),
          Field(
            'interest',
            t('Interest ₹', 'వడ్డీ ₹'),
            digits: 2,
            initial: draft == null ? '0' : decimal(draft['interest']),
          ),
          methodField(draft?['method'] ?? 'CASH'),
        ],
        note: [
          c['name'],
          "${t('Principal', 'అసలు')} ${money(c['principal'])} · ${t('Interest', 'వడ్డీ')} ${money(c['interest'])}",
        ].join('\n'),
        initialError: warning,
        check: (payment) => RepaymentIssue.check(c, payment)?.message(te, c),
      );
      if (v == null || !mounted || !await reference(v)) return;
      final sum = v['principal'] + v['interest'];
      if (!await confirm(
        t('Payment received?', 'చెల్లింపు అందిందా?'),
        "${c['name']} · ${money(sum)} · ${statusText(v['method'])}",
      )) {
        return;
      }
      try {
        final result = await run('repay', {'customerId': c['id'], ...v});
        if (result != null) openReceipt(result['id']);
        return;
      } on RepaymentIssue catch (issue) {
        if (!mounted) return;
        // A concurrent payment can reduce the due amount. Use a freshly
        // authorized snapshot, never the amount shown before the rejection.
        final fresh = items(
          'customers',
        ).where((row) => row['id'] == c['id']).firstOrNull;
        if (fresh == null || issue == RepaymentIssue.nothingDue) {
          toast(issue.message(te));
          return;
        }
        c = fresh;
        draft = v;
        warning = issue.message(te, c);
      }
    }
  }

  Json? get ownShift => items(
    'shifts',
  ).where((s) => s['status'] == 'OPEN' && s['mine'] == true).firstOrNull;
  Future<Json?> chooseProduct() async {
    final list = products
        .where((p) => ownShift == null || p['nozzle'] == ownShift!['nozzle'])
        .toList();
    if (role == 'ATTENDANT' && ownShift == null) {
      toast(t('Open your shift first.', 'ముందుగా షిఫ్ట్ ప్రారంభించండి.'));
      return null;
    }
    if (list.isEmpty) {
      toast(t('No fuel available.', 'ఇంధనం అందుబాటులో లేదు.'));
      return null;
    }
    if (list.length == 1) return list.first;
    final result = await ask(t('Select nozzle', 'నాజిల్ ఎంచుకోండి'), [
      fuelField(list),
    ]);
    return product(result?['productId']);
  }

  Future<String?> scanToken() async {
    if (widget.api.demo) {
      final useCamera = await showDialog<bool>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(t('Demo QR', 'డెమో QR')),
          children: [
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(t('Use sample driver', 'నమూనా డ్రైవర్‌ను ఎంచుకోండి')),
              onTap: () => Navigator.pop(ctx, false),
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_scanner),
              title: Text(t('Scan demo QR', 'డెమో QR స్కాన్ చేయండి')),
              subtitle: Text(
                t(
                  'Use a code from this demo session.',
                  'ఈ డెమోలో జారీ చేసిన కోడ్‌ను వాడండి.',
                ),
              ),
              onTap: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      );
      if (!mounted || useCamera == null) return null;
      if (!useCamera) {
        final sample = data['demoDriverToken'] as String?;
        if (sample == null) {
          toast(
            t(
              'Issue a new driver QR first.',
              'ముందుగా డ్రైవర్ QR జారీ చేయండి.',
            ),
          );
        }
        return sample;
      }
    }
    if (!mounted) return null;
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => ScanScreen(te: te)),
    );
    if (!mounted || code == null) return null;
    if (widget.api.demo &&
        code != data['demoDriverToken'] &&
        code != data['demoCustomerToken']) {
      toast(
        t(
          'This demo QR is invalid or revoked.',
          'ఈ డెమో QR చెల్లదు లేదా రద్దయింది.',
        ),
      );
      return null;
    }
    return code;
  }

  void scan({bool repay = false}) async {
    final token = await scanToken();
    if (!mounted || token == null) return;
    final customer = await run('lookup', {'token': token});
    if (customer == null) return;
    if (repay) {
      collectPayment(customer);
      return;
    }
    if (!await useAdvance(customer, {'token': token}) || !mounted) return;
    final p = await chooseProduct();
    if (p == null || !mounted) return;
    final vehicle = await ask(customer['name'], [
      Field(
        'vehicle',
        t('Vehicle registration', 'వాహన సంఖ్య'),
        initial: widget.api.demo ? 'AP 16 AB 2486' : '',
      ),
    ], note: nozzleText(p));
    if (vehicle == null || !mounted) return;
    final v = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => Keypad(
          product: p,
          te: te,
          lookup: customer,
          vehicle: vehicle['vehicle'],
        ),
      ),
    );
    if (v != null) {
      final result = await run('request', {
        'productId': p['id'],
        'token': token,
        'vehicle': v['vehicle'],
        'amount': v['amount'],
      });
      if (result != null) go('fills');
    }
  }

  void sale({Json? request}) async {
    final p = request == null
        ? await chooseProduct()
        : product(request['productId']);
    if (p == null || !mounted) return;
    final v = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => Keypad(product: p, te: te, request: request),
      ),
    );
    if (v == null) return;
    if (request == null) {
      final payment = await ask(t('Payment details', 'చెల్లింపు వివరాలు'), [
        methodField(),
        Field(
          'vehicle',
          t('Vehicle (optional)', 'వాహనం (ఐచ్ఛికం)'),
          required: false,
        ),
      ]);
      if (payment == null) return;
      v.addAll(payment);
      if (!await reference(v)) return;
    } else {
      v.addAll({
        'method': 'CREDIT',
        'requestId': request['id'],
        'vehicle': request['vehicle'],
      });
    }
    if (await confirm(
      t('Create bill?', 'బిల్లు ఇవ్వాలా?'),
      "${fuelName(p['name'], te)} · ${litres(v['volume'])}\n${money(v['amount'])} · ${statusText(v['method'])}\n${v['vehicle'] ?? ''}",
    )) {
      final res = await run('sale', {
        ...v,
        'productId': p['id'],
        'nozzle': p['nozzle'],
      });
      if (res != null) openReceipt(res['id']);
    }
  }

  void openReceipt(dynamic id) {
    final b = [
      ...items('bills'),
      ...items('entries'),
    ].where((e) => e['id'] == id).firstOrNull;
    if (b == null || !mounted) return;
    final driver = items(
      'drivers',
    ).where((d) => d['id'] == b['driverId']).firstOrNull;
    final account = items(
      'customers',
    ).where((c) => c['id'] == b['customerId']).firstOrNull;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Receipt(
          te: te,
          b: b,
          driver: driver?['name'],
          station: data['station'],
          fuel: fuel(b),
          available: account?['available'],
        ),
      ),
    );
  }
}
