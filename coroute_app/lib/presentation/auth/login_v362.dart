part of 'login_screen.dart';

// v3.62 wave 6 sign-in and create account (boards Start_SignIn, Start_SignUp, Start_Profile, Start_Bike,
// Start_Emergency, Start_Dark), shown only with `redesignV362` on. Layout only:
//  * sign-in uses the same fields, [_handleSignIn], Google, ride lock and forgot-password sheet;
//  * create account pages through the SAME controllers in four steps; only the last step's button submits, and it
//    runs the unchanged [_handleRegistration] (same checks in the same order, one `registerRider` call). When a check
//    fails, the step that owns the field opens with the same error text. "Continue" never checks or sends anything.
//  * the board's verify-before-profile order cannot happen: the account needs the phone, bike and emergency contact up
//    front. Home town, bike make / colour / tank / mileage, and medical info at sign-up are not sent by
//    `registerRider`, so they are not drawn (medical info is in the safety details after sign-in).

extension _LoginV362 on _LoginScreenState {
  static const int _steps = 4;

  /// The step that owns the field a registration error is about (the texts of [_handleRegistration]).
  static int stepForError(String? e) {
    final m = (e ?? '').toLowerCase();
    if (m.contains('emergency contact') || m.contains('terms of use')) return 3;
    if (m.contains('bike number')) return 2;
    if (m.contains('callsign or full name') || m.contains('mobile number')) return 1;
    if (m.contains('email') || m.contains('password')) return 0;
    return 3;
  }

  void _v362SetStep(int n) {
    // ignore: invalid_use_of_protected_member
    setState(() => _v362Step = n.clamp(0, _steps - 1));
  }

  Future<void> _v362Register() async {
    await _handleRegistration();
    if (!mounted || _errorMessage == null) return;
    _v362SetStep(stepForError(_errorMessage));
  }

  Widget _scaffoldV362(BuildContext context) {
    return Scaffold(
      key: Key(_register ? 'signup_v362' : 'signin_v362'),
      resizeToAvoidBottomInset: true,
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_register) _v362SignUpHead() else _v362SignInHead(),
                const SizedBox(height: Space.s16),
                if (_sessionNotice != null && _errorMessage == null) ...[
                  RideAlert(
                    tier: AlertTier.normal,
                    title: _sessionNotice!,
                    message: 'You were signed out. Sign in to continue.',
                    // ignore: invalid_use_of_protected_member
                    onDismiss: () => setState(() => _sessionNotice = null),
                  ),
                  const SizedBox(height: Space.s16),
                ],
                if (_errorMessage != null) ...[
                  RideAlert(tier: AlertTier.important, title: _errorMessage!),
                  const SizedBox(height: Space.s16),
                ],
                AnimatedSwitcher(
                  duration: Motion.tab,
                  child: KeyedSubtree(
                    key: ValueKey<String>('${_register}_$_v362Step'),
                    child: _register ? _v362SignUpStep() : _buildSignInForm(),
                  ),
                ),
                if (!_register) _buildLegalFooter(),
                const SizedBox(height: Space.s8),
                const OsCall112(buttonKey: Key('login_call_112')),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _v362SignInHead() => Column(children: [
        const CoRouteAppIcon(size: 56, semanticLabel: null),
        const SizedBox(height: Space.s12),
        Semantics(header: true, child: Text(osT('v362.start.signin.title'), textAlign: TextAlign.center, style: AppText.headline.copyWith(fontSize: 28))),
        const SizedBox(height: Space.s4),
        Text('Ride together, safely.', textAlign: TextAlign.center, style: AppText.body.copyWith(color: AppTheme.textMuted)),
        const SizedBox(height: Space.s8),
        const OsLaneMarks(),
      ]);

  Widget _v362SignUpHead() {
    final titles = [
      (osT('v362.start.signup.s1.title'), osT('v362.start.signup.s1.sub')),
      (osT('v362.start.signup.s2.title'), 'Your group sees these. Kept for emergencies.'),
      (osT('v362.start.signup.s3.title'), osT('v362.start.signup.s3.sub')),
      (osT('v362.start.signup.s4.title'), 'Needed to ride with a group'),
    ];
    final (t, sub) = titles[_v362Step];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OsStepHeader(step: _v362Step + 1, total: _steps),
      const SizedBox(height: Space.s12),
      OsHero(title: t, sub: sub, icon: const [Icons.badge_outlined, Icons.person_outline_rounded, Icons.two_wheeler_rounded, Icons.health_and_safety_outlined][_v362Step]),
    ]);
  }

  Widget _v362Nav({required Widget primary}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: Space.s16),
        primary,
        if (_v362Step > 0) ...[
          const SizedBox(height: Space.s8),
          DsButton(key: const Key('signup_v362_back'), label: osT('v362.start.back'), tone: DsButtonTone.outline, onPressed: _isLoading ? null : () => _v362SetStep(_v362Step - 1)),
        ],
      ]);

  Widget _v362Continue() => DsButton(
        key: const Key('signup_v362_continue'),
        label: osT('v362.start.continue'),
        icon: Icons.arrow_forward_rounded,
        onPressed: () => _v362SetStep(_v362Step + 1),
      );

  Widget _v362SignUpStep() {
    final gap = const SizedBox(height: Space.s12);
    switch (_v362Step) {
      case 0:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _googleButton(),
          const SizedBox(height: Space.s16),
          _or(),
          const SizedBox(height: Space.s16),
          TextField(
            controller: _regEmailController,
            inputFormatters: [LengthLimitingTextInputFormatter(AppConstants.maxEmailLength)],
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            style: AppText.body,
            decoration: _dec('Email', icon: Icons.mail_outline_rounded),
          ),
          gap,
          TextField(
            controller: _regPasswordController,
            obscureText: _obscureRegPassword,
            textInputAction: TextInputAction.next,
            style: AppText.body,
            decoration: _dec(
              'Password',
              hint: 'At least 8 characters',
              icon: Icons.lock_outline_rounded,
              // ignore: invalid_use_of_protected_member
              suffix: _eye(_obscureRegPassword, () => setState(() => _obscureRegPassword = !_obscureRegPassword)),
            ),
          ),
          gap,
          TextField(
            controller: _regConfirmPasswordController,
            obscureText: _obscureRegConfirmPassword,
            textInputAction: TextInputAction.done,
            style: AppText.body,
            decoration: _dec(
              'Confirm password',
              icon: Icons.lock_outline_rounded,
              // ignore: invalid_use_of_protected_member
              suffix: _eye(_obscureRegConfirmPassword, () => setState(() => _obscureRegConfirmPassword = !_obscureRegConfirmPassword)),
            ),
          ),
          _v362Nav(primary: _v362Continue()),
          const SizedBox(height: Space.s8),
          _switchLink('Have an account?', 'Sign in', () => _setMode(false)),
        ]);
      case 1:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _regNameController,
            inputFormatters: [LengthLimitingTextInputFormatter(AppConstants.maxCallsignLength)],
            textInputAction: TextInputAction.next,
            style: AppText.body,
            decoration: _dec('Name or callsign', icon: Icons.person_outline_rounded),
          ),
          gap,
          TextField(
            controller: _regPhoneController,
            inputFormatters: [LengthLimitingTextInputFormatter(AppConstants.maxPhoneInputLength)],
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.done,
            style: AppText.body,
            decoration: _dec('Phone', icon: Icons.phone_outlined),
          ),
          _v362Nav(primary: _v362Continue()),
        ]);
      case 2:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DsSegment<bool>(
            values: const [false, true],
            selected: _isRegPillion,
            label: (pillion) => pillion ? 'Pillion' : 'Rider',
            // ignore: invalid_use_of_protected_member
            onChanged: (pillion) => setState(() => _isRegPillion = pillion),
          ),
          gap,
          if (!_isRegPillion) ...[
            Semantics(header: true, child: DsSectionHeader('Vehicle type')),
            const SizedBox(height: Space.s8),
            // The same six vehicle types the gateway stores, as tiles instead of a drop-down.
            for (final v in _vehicleTypes) ...[
              OsChoiceTile(
                key: ValueKey('signup_v362_vehicle_$v'),
                title: v,
                selected: _selectedVehicle == v,
                // ignore: invalid_use_of_protected_member
                onTap: () => setState(() => _selectedVehicle = v),
              ),
              const SizedBox(height: Space.s8),
            ],
            TextField(
              controller: _regVehicleNoController,
              inputFormatters: [LengthLimitingTextInputFormatter(AppConstants.maxVehicleNoLength)],
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.done,
              style: AppText.body,
              decoration: _dec('Bike number', hint: 'KA 01 AB 1234'),
            ),
          ] else
            Row(children: [
              Icon(Icons.check_circle_outline_rounded, size: 20, color: AppTheme.success),
              const SizedBox(width: Space.s8),
              Expanded(child: Text('No bike number needed.', style: AppText.label)),
            ]),
          _v362Nav(primary: _v362Continue()),
        ]);
      default:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DsCard(
            tinted: true,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.emergency_outlined, size: 22, color: AppTheme.sos),
              const SizedBox(width: 10),
              // The emergency contact note, word for word from the profile form.
              Expanded(child: Text(ProfileForm.contactNote, style: AppText.body)),
            ]),
          ),
          gap,
          TextField(
            controller: _regEmergencyNameController,
            inputFormatters: [LengthLimitingTextInputFormatter(AppConstants.maxContactNameLength)],
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            style: AppText.body,
            decoration: _dec('Contact name', icon: Icons.person_outline_rounded),
          ),
          gap,
          TextField(
            controller: _regEmergencyPhoneController,
            inputFormatters: [LengthLimitingTextInputFormatter(AppConstants.maxPhoneInputLength)],
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.done,
            style: AppText.body,
            decoration: _dec('Contact phone', icon: Icons.phone_outlined),
          ),
          const SizedBox(height: Space.s12),
          Row(children: [
            Checkbox(
              key: const Key('signup_v362_terms'),
              value: _acceptedTerms,
              // ignore: invalid_use_of_protected_member
              onChanged: (v) => setState(() => _acceptedTerms = v ?? false),
            ),
            Expanded(
              child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text('I accept the ', style: AppText.label),
                _link('Terms', _termsUrl),
                Text(' and ', style: AppText.label),
                _link('Privacy Policy', _privacyUrl),
              ]),
            ),
          ]),
          _v362Nav(
            primary: DsButton(
              key: const Key('signup_v362_create'),
              label: _isLoading ? 'Creating account…' : 'Create account',
              onPressed: _isLoading ? null : _v362Register,
            ),
          ),
        ]);
    }
  }
}
