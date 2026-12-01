'use strict';
/**
 * Share Kit multi-language template definitions (en, hi, te; fallback -> en).
 * Covers all 7 shareable items across message (WhatsApp/SMS), image specs, link previews (OG) and emails.
 *
 * Rules enforced by templates.js:
 *   - Fixed {{variables}} per template; unknown variables refused.
 *   - All app share messages/images/OGs are Play-policy neutral (no prices or buying words).
 *   - WhatsApp / SMS messages: bold *first line*, at most 4 lines + link on its own last line, plain text (no default emoji).
 *   - Guardian live links NEVER expose location/route in OG previews and have no share image.
 *   - SOS / emergency / safe-now SMS are never touched here.
 */
const LANGUAGES = Object.freeze(['en', 'hi', 'te']);

const v = (name, sample, description) => ({ name, sample, description });

const MESSAGE_FIELDS = Object.freeze({
  text: { label: 'WhatsApp / SMS text', max: 420, multiline: true },
});

const IMAGE_FIELDS = Object.freeze({
  layout: { label: 'Layout ID', max: 40 },
  headline: { label: 'Headline', max: 80 },
  subline: { label: 'Subline', max: 120 },
  badge: { label: 'Badge label', max: 40 },
});

const OG_FIELDS = Object.freeze({
  title: { label: 'Preview title', max: 90 },
  description: { label: 'Preview description', max: 200 },
  layout: { label: 'Image layout', max: 40 },
});

const SHARE_EMAIL_FIELDS = Object.freeze({
  subject: { label: 'Subject', max: 150 },
  preheader: { label: 'Preheader', max: 160 },
  heading: { label: 'Heading', max: 120 },
  intro: { label: 'Intro', max: 1000, multiline: true },
  buttonLabel: { label: 'Button label', max: 40 },
  footer: { label: 'Footer', max: 600, multiline: true },
});

const SHARE_KIT_DEFINITIONS = Object.freeze({
  // =================================================================== 1. Ride invite
  share_ride_invite_msg: {
    label: 'Ride invite message',
    item: 'ride_invite',
    channel: 'message',
    playNeutral: true,
    description: 'WhatsApp and SMS share message when inviting riders to a live ride (code + link).',
    fields: MESSAGE_FIELDS,
    variables: [
      v('host', 'Anu', 'Host first name'),
      v('rideName', 'Nandi Hills', 'Ride name or destination'),
      v('date', 'Sun 22 Nov, 6:30 am', 'Start date and time'),
      v('code', 'ANUHILLS', 'Ride join code'),
      v('link', 'https://coroute.example/join/ANUHILLS', 'Join link'),
    ],
    defaults: {
      text: '*Join {{host}}\'s ride: {{rideName}}*\n{{date}}\nRide code: {{code}}\nLive group map and SOS on CoRoute.\n{{link}}',
    },
    translations: {
      hi: {
        text: '*{{host}} की राइड में जुड़ें: {{rideName}}*\n{{date}}\nराइड कोड: {{code}}\nCoRoute पर लाइव ग्रुप मैप और SOS।\n{{link}}',
      },
      te: {
        text: '*{{host}} రైడ్‌లో చేరండి: {{rideName}}*\n{{date}}\nరైడ్ కోడ్: {{code}}\nCoRoute లో లైవ్ గ్రూప్ మ్యాప్ మరియు SOS.\n{{link}}',
      },
    },
  },
  share_ride_invite_image: {
    label: 'Ride invite share image',
    item: 'ride_invite',
    channel: 'image',
    playNeutral: true,
    description: 'Phone-rendered share image for a ride invite (ride name, date, destination, host first name, code, QR).',
    fields: IMAGE_FIELDS,
    variables: [
      v('host', 'Anu', 'Host first name'),
      v('rideName', 'Nandi Hills Sunrise', 'Ride name'),
      v('destination', 'Nandi Hills', 'Destination name'),
      v('date', 'Sun 22 Nov, 6:30 am', 'Date and time'),
      v('code', 'ANUHILLS', 'Join code'),
    ],
    defaults: {
      layout: 'ride_invite',
      headline: '{{rideName}}',
      subline: 'Hosted by {{host}} · Destination: {{destination}} · {{date}}',
      badge: 'Code {{code}}',
    },
    translations: {
      hi: {
        layout: 'ride_invite',
        headline: '{{rideName}}',
        subline: 'होस्ट {{host}} · गंतव्य: {{destination}} · {{date}}',
        badge: 'कोड {{code}}',
      },
      te: {
        layout: 'ride_invite',
        headline: '{{rideName}}',
        subline: 'హోస్ట్ {{host}} · గమ్యం: {{destination}} · {{date}}',
        badge: 'కోడ్ {{code}}',
      },
    },
  },
  share_ride_invite_og: {
    label: 'Ride invite link preview',
    item: 'ride_invite',
    channel: 'og',
    playNeutral: true,
    description: 'Link preview title, description and OG image layout for /join/<CODE>. Host first name, ride, destination and rider count only.',
    fields: OG_FIELDS,
    variables: [
      v('title', 'Join Anu\'s ride: Nandi Hills', 'Formatted invite title'),
      v('rideName', 'Nandi Hills Sunrise', 'Ride name'),
      v('when', 'Sun 22 Nov, 6:30 am', 'Day and time'),
      v('ridersText', '3 riders so far', 'Rider count line'),
    ],
    defaults: {
      layout: 'ride',
      title: '{{title}}',
      description: '{{rideName}} · {{when}} · {{ridersText}} · Live group map and SOS on CoRoute.',
    },
    translations: {
      hi: {
        layout: 'ride',
        title: '{{title}}',
        description: '{{rideName}} · {{when}} · {{ridersText}} · CoRoute पर लाइव ग्रुप मैप और SOS।',
      },
      te: {
        layout: 'ride',
        title: '{{title}}',
        description: '{{rideName}} · {{when}} · {{ridersText}} · CoRoute లో లైవ్ గ్రూప్ మ్యాప్ మరియు SOS.',
      },
    },
  },
  share_ride_invite_email: {
    label: 'Ride invite e-mail',
    item: 'ride_invite',
    channel: 'email',
    description: 'E-mail invitation sent for a group ride.',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('host', 'Anu', 'Host first name'),
      v('rideName', 'Nandi Hills Sunrise', 'Ride name'),
      v('destination', 'Nandi Hills', 'Destination'),
      v('date', 'Sun 22 Nov, 6:30 am', 'Start time'),
      v('code', 'ANUHILLS', 'Ride join code'),
      v('joinUrl', 'https://coroute.example/join/ANUHILLS', 'Join link'),
    ],
    defaults: {
      subject: '{{host}} invited you to ride: {{rideName}}',
      preheader: '{{date}} · Destination: {{destination}} · Code {{code}}',
      heading: 'Join {{host}} on {{rideName}}',
      intro: '{{host}} invited you to a CoRoute group ride to {{destination}} on {{date}}.\n\nUse join code {{code}} or tap below for the live group map, intercom and safety alerts.',
      buttonLabel: 'Open ride invite',
      footer: 'You get this e-mail because a rider invited you to join their CoRoute ride.',
    },
    translations: {
      hi: {
        subject: '{{host}} ने आपको राइड पर बुलाया है: {{rideName}}',
        preheader: '{{date}} · गंतव्य: {{destination}} · कोड {{code}}',
        heading: '{{host}} के साथ {{rideName}} में जुड़ें',
        intro: '{{host}} ने आपको {{date}} को {{destination}} की ग्रुप राइड में बुलाया है।\n\nकोड {{code}} डालें या नीचे बटन खोलें।',
        buttonLabel: 'राइड आमंत्रण खोलें',
        footer: 'यह ईमेल आपको CoRoute राइड आमंत्रण के कारण मिला है।',
      },
      te: {
        subject: '{{host}} మిమ్మల్ని రైడ్‌కు ఆహ్వానించారు: {{rideName}}',
        preheader: '{{date}} · గమ్యం: {{destination}} · కోడ్ {{code}}',
        heading: '{{host}} తో {{rideName}} లో చేరండి',
        intro: '{{date}} న {{destination}} గ్రూప్ రైడ్ కోసం {{host}} మిమ్మల్ని ఆహ్వానించారు.\n\nజాయిన్ కోడ్ {{code}} ఉపయోగించండి లేదా క్రింది లింక్ తెరవండి.',
        buttonLabel: 'రైడ్ ఆహ్వానం తెరవండి',
        footer: 'CoRoute గ్రూప్ రైడ్ ఆహ్వానం వల్ల మీకు ఈ ఇమెయిల్ వచ్చింది.',
      },
    },
  },

  // =================================================================== 2. Planned trip (TRP-)
  share_trip_invite_msg: {
    label: 'Planned trip invite message',
    item: 'planned_trip',
    channel: 'message',
    playNeutral: true,
    description: 'WhatsApp / SMS invite for a planned trip (TRP-).',
    fields: MESSAGE_FIELDS,
    variables: [
      v('host', 'Anu', 'Host first name'),
      v('tripName', 'Chikmagalur Weekend', 'Planned trip name'),
      v('date', 'Sat 29 Nov, 6:00 am', 'Planned start time'),
      v('destination', 'Chikmagalur', 'Destination'),
      v('link', 'https://coroute.example/join/TRP92AF', 'Trip invite link'),
    ],
    defaults: {
      text: '*Planned ride: {{tripName}}*\n{{date}} · Destination: {{destination}}\nHost: {{host}} · RSVP on CoRoute.\n{{link}}',
    },
    translations: {
      hi: {
        text: '*नियोजित राइड: {{tripName}}*\n{{date}} · गंतव्य: {{destination}}\nहोस्ट: {{host}} · CoRoute पर RSVP करें।\n{{link}}',
      },
      te: {
        text: '*ప్లాన్ చేసిన రైడ్: {{tripName}}*\n{{date}} · గమ్యం: {{destination}}\nహోస్ట్: {{host}} · CoRoute లో RSVP చేయండి.\n{{link}}',
      },
    },
  },
  share_trip_invite_image: {
    label: 'Planned trip share image',
    item: 'planned_trip',
    channel: 'image',
    playNeutral: true,
    description: 'Share image for a planned trip page.',
    fields: IMAGE_FIELDS,
    variables: [
      v('tripName', 'Chikmagalur Weekend', 'Trip name'),
      v('destination', 'Chikmagalur', 'Destination'),
      v('date', 'Sat 29 Nov, 6:00 am', 'Date'),
      v('host', 'Anu', 'Host first name'),
    ],
    defaults: {
      layout: 'planned_trip',
      headline: '{{tripName}}',
      subline: 'By {{host}} · {{destination}} · {{date}}',
      badge: 'Planned ride',
    },
    translations: {
      hi: {
        layout: 'planned_trip',
        headline: '{{tripName}}',
        subline: 'होस्ट {{host}} · {{destination}} · {{date}}',
        badge: 'नियोजित राइड',
      },
      te: {
        layout: 'planned_trip',
        headline: '{{tripName}}',
        subline: 'హోస్ట్ {{host}} · {{destination}} · {{date}}',
        badge: 'ప్లాన్ రైడ్',
      },
    },
  },
  share_trip_invite_og: {
    label: 'Planned trip link preview',
    item: 'planned_trip',
    channel: 'og',
    playNeutral: true,
    description: 'Dynamic OG metadata and preview layout for a planned trip link.',
    fields: OG_FIELDS,
    variables: [
      v('tripName', 'Chikmagalur Weekend', 'Trip title'),
      v('host', 'Anu', 'Host first name'),
      v('destination', 'Chikmagalur', 'Destination name'),
      v('date', 'Sat 29 Nov, 6:00 am', 'Scheduled date/time'),
    ],
    defaults: {
      layout: 'trip',
      title: '{{tripName}} · Planned on CoRoute',
      description: 'With {{host}} to {{destination}} on {{date}}. Tap to view the plan and RSVP.',
    },
    translations: {
      hi: {
        layout: 'trip',
        title: '{{tripName}} · CoRoute पर नियोजित',
        description: '{{host}} के साथ {{date}} को {{destination}} तक। RSVP करने के लिए खोलें।',
      },
      te: {
        layout: 'trip',
        title: '{{tripName}} · CoRoute లో ప్లాన్',
        description: '{{host}} తో {{date}} న {{destination}} వరకు. RSVP కోసం తెరవండి.',
      },
    },
  },
  share_trip_invite_email: {
    label: 'Planned trip invite e-mail',
    item: 'planned_trip',
    channel: 'email',
    description: 'Sent when inviting a rider to a planned trip.',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('host', 'Anu', 'Host first name'),
      v('tripName', 'Chikmagalur Weekend', 'Trip name'),
      v('destination', 'Chikmagalur', 'Destination'),
      v('date', 'Sat 29 Nov, 6:00 am', 'Date and time'),
      v('tripUrl', 'https://coroute.example/trips/TRP-AB12CD34', 'Planned trip URL'),
    ],
    defaults: {
      subject: 'Trip invite: {{tripName}}',
      preheader: '{{host}} planned a ride to {{destination}} on {{date}}.',
      heading: 'You are invited: {{tripName}}',
      intro: '{{host}} invited you to join the planned ride **{{tripName}}** heading to {{destination}} on {{date}}.\n\nConfirm your spot and check the pre-ride checklist in CoRoute.',
      buttonLabel: 'View trip plan',
      footer: 'Sent for your planned CoRoute trip.',
    },
    translations: {
      hi: {
        subject: 'ट्रिप आमंत्रण: {{tripName}}',
        preheader: '{{host}} ने {{date}} को {{destination}} राइड तय की है।',
        heading: 'राइड आमंत्रण: {{tripName}}',
        intro: '{{host}} ने आपको {{date}} को {{destination}} जाने वाली राइड {{tripName}} में बुलाया है।',
        buttonLabel: 'ट्रिप प्लान देखें',
        footer: 'आपकी CoRoute ट्रिप योजना के लिए भेजा गया।',
      },
      te: {
        subject: 'ట్రిప్ ఆహ్వానం: {{tripName}}',
        preheader: '{{host}} {{date}} న {{destination}} కు రైడ్ ప్లాన్ చేశారు.',
        heading: 'ట్రిప్ ఆహ్వానం: {{tripName}}',
        intro: '{{date}} న {{destination}} వెళ్లే {{tripName}} రైడ్‌కు {{host}} మిమ్మల్ని ఆహ్వానించారు.',
        buttonLabel: 'ట్రిప్ ప్లాన్ చూడండి',
        footer: 'మీ CoRoute ట్రిప్ ప్లాన్ కోసం పంపబడింది.',
      },
    },
  },
  planned_trip_reminder_email: {
    label: 'Planned trip reminder e-mail',
    item: 'planned_trip',
    channel: 'email',
    lifecycle: true,
    description: 'Reminder e-mail before a planned trip starts.',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('name', 'Asha', 'Rider first name'),
      v('tripName', 'Chikmagalur Weekend', 'Trip name'),
      v('date', 'Tomorrow, 6:00 am', 'Start time'),
      v('destination', 'Chikmagalur', 'Destination'),
      v('tripUrl', 'https://coroute.example/trips/TRP-AB12CD34', 'Trip link'),
    ],
    defaults: {
      subject: 'Reminder: {{tripName}} starts {{date}}',
      preheader: 'Destination: {{destination}}. Review your checklist before rollout.',
      heading: '{{tripName}} starts soon',
      intro: 'Hi {{name}}, your planned ride **{{tripName}}** to {{destination}} starts {{date}}.\n\nCheck your helmet, fuel and pre-ride checklist so everyone leaves on time.',
      buttonLabel: 'Open checklist',
      footer: 'You get this reminder because you replied Going or Maybe.',
    },
  },
  planned_trip_change_email: {
    label: 'Planned trip update e-mail',
    item: 'planned_trip',
    channel: 'email',
    lifecycle: true,
    description: 'Sent when the host updates the time or route of a planned trip.',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('name', 'Asha', 'Rider first name'),
      v('host', 'Anu', 'Host first name'),
      v('tripName', 'Chikmagalur Weekend', 'Trip name'),
      v('summary', 'Start time moved to 6:30 am', 'What changed'),
      v('tripUrl', 'https://coroute.example/trips/TRP-AB12CD34', 'Trip link'),
    ],
    defaults: {
      subject: 'Updated plan: {{tripName}}',
      preheader: '{{summary}}',
      heading: 'Trip plan updated',
      intro: 'Hi {{name}}, {{host}} updated **{{tripName}}**:\n\n{{summary}}',
      buttonLabel: 'See updated plan',
      footer: 'Sent to riders on {{tripName}}.',
    },
  },
  planned_trip_cancel_email: {
    label: 'Planned trip cancelled e-mail',
    item: 'planned_trip',
    channel: 'email',
    lifecycle: true,
    description: 'Sent when the host cancels a planned trip.',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('name', 'Asha', 'Rider first name'),
      v('host', 'Anu', 'Host first name'),
      v('tripName', 'Chikmagalur Weekend', 'Trip name'),
      v('note', 'Rescheduling to next Sunday due to rain', 'Optional host note'),
      v('tripUrl', 'https://coroute.example/trips/TRP-AB12CD34', 'Trips link'),
    ],
    defaults: {
      subject: 'Cancelled: {{tripName}}',
      preheader: '{{host}} cancelled this planned ride.',
      heading: '{{tripName}} was cancelled',
      intro: 'Hi {{name}}, {{host}} cancelled the planned ride **{{tripName}}**.\n\n{{note}}',
      buttonLabel: 'View trips',
      footer: 'Sent to riders on {{tripName}}.',
    },
  },

  // =================================================================== 3. Friend invite ("referral")
  share_friend_invite_msg: {
    label: 'Friend invite message',
    item: 'friend_invite',
    channel: 'message',
    playNeutral: true,
    description: 'Friend invite share text (acts as CoRoute referral link; no reward claims).',
    fields: MESSAGE_FIELDS,
    variables: [
      v('username', 'SwiftFalcon482', 'Inviter username without @'),
      v('code', 'FRND8421', 'Friend invite code'),
      v('link', 'https://coroute.example/join/friend/FRND8421', 'Friend invite URL'),
    ],
    defaults: {
      text: '*Ride with me on CoRoute*\nAdd @{{username}} as a friend (code {{code}}).\nLive group maps, intercom and SOS alerts.\n{{link}}',
    },
    translations: {
      hi: {
        text: '*मेरे साथ CoRoute पर राइड करें*\n@{{username}} को मित्र जोड़ें (कोड {{code}})।\nलाइव ग्रुप मैप, इंटरकॉम और SOS अलर्ट।\n{{link}}',
      },
      te: {
        text: '*CoRoute లో నాతో కలిసి రైడ్ చేయండి*\n@{{username}} ని ఫ్రెండ్‌గా కలపండి (కోడ్ {{code}}).\nలైవ్ గ్రూప్ మ్యాప్, ఇంటర్‌కామ్ మరియు SOS అలర్ట్స్.\n{{link}}',
      },
    },
  },
  share_friend_invite_image: {
    label: 'Friend invite share image',
    item: 'friend_invite',
    channel: 'image',
    playNeutral: true,
    description: 'Friend invite card image ("Ride with me on CoRoute", inviter first name, optional photo, QR).',
    fields: IMAGE_FIELDS,
    variables: [
      v('firstName', 'Asha', 'Inviter first name'),
      v('code', 'FRND8421', 'Invite code'),
    ],
    defaults: {
      layout: 'friend_invite',
      headline: 'Ride with me on CoRoute',
      subline: 'From {{firstName}} · Live group safety and routes',
      badge: 'Code {{code}}',
    },
    translations: {
      hi: {
        layout: 'friend_invite',
        headline: 'मेरे साथ CoRoute पर राइड करें',
        subline: '{{firstName}} की ओर से · लाइव ग्रुप सुरक्षा',
        badge: 'कोड {{code}}',
      },
      te: {
        layout: 'friend_invite',
        headline: 'CoRoute లో నాతో కలిసి రైడ్ చేయండి',
        subline: '{{firstName}} నుండి · లైవ్ గ్రూప్ భద్రత',
        badge: 'కోడ్ {{code}}',
      },
    },
  },
  share_friend_invite_og: {
    label: 'Friend invite link preview',
    item: 'friend_invite',
    channel: 'og',
    playNeutral: true,
    description: 'Generic friend-invite preview for crawlers (never exposes whose code it is).',
    fields: OG_FIELDS,
    variables: [],
    defaults: {
      layout: 'friend',
      title: 'You have a riding friend invite on CoRoute',
      description: 'Add your friend, plan rides together and keep each other safe with SOS and crash alerts.',
    },
    translations: {
      hi: {
        layout: 'friend',
        title: 'CoRoute पर आपके लिए मित्र आमंत्रण है',
        description: 'साथ में राइड प्लान करें और SOS व क्रैश अलर्ट से सुरक्षित रहें।',
      },
      te: {
        layout: 'friend',
        title: 'CoRoute లో మీకు రైడింగ్ ఫ్రెండ్ ఆహ్వానం ఉంది',
        description: 'మీ స్నేహితుడిని కలపండి, కలిసి రైడ్ ప్లాన్ చేయండి మరియు SOS భద్రత పొందండి.',
      },
    },
  },
  share_friend_invite_email: {
    label: 'Friend invite e-mail',
    item: 'friend_invite',
    channel: 'email',
    description: 'E-mail sent when sharing a friend invite link.',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('firstName', 'Asha', 'Inviter first name'),
      v('code', 'FRND8421', 'Invite code'),
      v('inviteUrl', 'https://coroute.example/join/friend/FRND8421', 'Invite URL'),
    ],
    defaults: {
      subject: '{{firstName}} invited you to ride on CoRoute',
      preheader: 'Ride together with live group map, intercom and SOS alerts.',
      heading: 'Ride with {{firstName}} on CoRoute',
      intro: '{{firstName}} shared a CoRoute friend invite with you (code **{{code}}**).\n\nEvery rider gets crash detection, live SOS alerts and group ride tools for free.',
      buttonLabel: 'Accept friend invite',
      footer: 'If you already use CoRoute, opening this link connects your accounts as friends.',
    },
  },

  // =================================================================== 4. Club / crew invite
  share_club_invite_msg: {
    label: 'Club invite message',
    item: 'club_invite',
    channel: 'message',
    playNeutral: true,
    description: 'WhatsApp / SMS invite for a riding club or crew.',
    fields: MESSAGE_FIELDS,
    variables: [
      v('clubName', 'Deccan Moto Club', 'Club or crew name'),
      v('code', 'DMC2026', 'Club invite code'),
      v('link', 'https://coroute.example/clubs/join/DMC2026', 'Club join link'),
    ],
    defaults: {
      text: '*Join {{clubName}} on CoRoute*\nGroup rides, announcements and live safety.\nInvite code: {{code}}\n{{link}}',
    },
    translations: {
      hi: {
        text: '*CoRoute पर {{clubName}} से जुड़ें*\nग्रुप राइड्स, सूचनाएं और लाइव सुरक्षा।\nकोड: {{code}}\n{{link}}',
      },
      te: {
        text: '*CoRoute లో {{clubName}} లో చేరండి*\nగ్రూప్ రైడ్‌లు, ప్రకటనలు మరియు లైవ్ భద్రత.\nకోడ్: {{code}}\n{{link}}',
      },
    },
  },
  share_club_invite_image: {
    label: 'Club invite share image',
    item: 'club_invite',
    channel: 'image',
    playNeutral: true,
    description: 'Club / crew invite share graphic.',
    fields: IMAGE_FIELDS,
    variables: [
      v('clubName', 'Deccan Moto Club', 'Club name'),
      v('city', 'Hyderabad', 'Base city or region'),
      v('code', 'DMC2026', 'Club invite code'),
    ],
    defaults: {
      layout: 'club_invite',
      headline: '{{clubName}}',
      subline: 'Riding community · {{city}} · Join via CoRoute',
      badge: 'Club {{code}}',
    },
  },
  share_club_invite_og: {
    label: 'Club invite link preview',
    item: 'club_invite',
    channel: 'og',
    playNeutral: true,
    description: 'Dynamic OG link preview for /clubs/join/<CODE>. Club name and logo only.',
    fields: OG_FIELDS,
    variables: [
      v('clubName', 'Deccan Moto Club', 'Club name'),
    ],
    defaults: {
      layout: 'club',
      title: 'Join {{clubName}} on CoRoute',
      description: 'Ride with {{clubName}}. Upcoming group rides and live safety on CoRoute.',
    },
  },
  share_club_invite_email: {
    label: 'Club invite e-mail',
    item: 'club_invite',
    channel: 'email',
    description: 'Invitation e-mail for a club or operator roster.',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('clubName', 'Deccan Moto Club', 'Club name'),
      v('code', 'DMC2026', 'Invite code'),
      v('clubUrl', 'https://coroute.example/clubs/join/DMC2026', 'Join URL'),
    ],
    defaults: {
      subject: 'Club invite: {{clubName}} on CoRoute',
      preheader: 'Open this invite to follow {{clubName}} rides and announcements.',
      heading: 'Join {{clubName}}',
      intro: 'You are invited to join **{{clubName}}** on CoRoute (invite code **{{code}}**).\n\nSee upcoming group rides, route notes and safety check-ins in one place.',
      buttonLabel: 'Open club invite',
      footer: 'Sent on behalf of {{clubName}} on CoRoute.',
    },
  },

  // =================================================================== 5. Ride Guardian (live family link - generic OG, NO image)
  share_guardian_msg: {
    label: 'Family live link message',
    item: 'guardian_live',
    channel: 'message',
    playNeutral: true,
    description: 'Message shared with family for Ride Guardian live updates (no coordinates in text, no image).',
    fields: MESSAGE_FIELDS,
    variables: [
      v('riderFirstName', 'Asha', 'Rider first name'),
      v('validFor', '3 hours', 'How long the link stays active'),
      v('link', 'https://coroute.example/watch#token=sample', 'Private live watch link'),
    ],
    defaults: {
      text: '*Follow {{riderFirstName}}\'s ride on CoRoute*\nPrivate live ride updates for the next {{validFor}}.\nNo app or account needed.\n{{link}}',
    },
    translations: {
      hi: {
        text: '*CoRoute पर {{riderFirstName}} की राइड देखें*\nअगले {{validFor}} तक निजी लाइव अपडेट।\nबिना ऐप या अकाउंट के खुलता है।\n{{link}}',
      },
      te: {
        text: '*CoRoute లో {{riderFirstName}} రైడ్ చూడండి*\nవచ్చే {{validFor}} వరకు ప్రైవేట్ లైవ్ అప్‌డేట్‌లు.\nయాప్ లేదా ఖాతా అవసరం లేదు.\n{{link}}',
      },
    },
  },
  share_guardian_og: {
    label: 'Family live link preview (strictly generic)',
    item: 'guardian_live',
    channel: 'og',
    playNeutral: true,
    description: 'Generic OG preview for Ride Guardian /watch. NEVER includes location, coordinates or route.',
    fields: OG_FIELDS,
    variables: [],
    defaults: {
      layout: 'guardian_generic',
      title: 'Ride Guardian · CoRoute',
      description: 'Private live journey updates shared with family. No account needed.',
    },
  },
  share_guardian_email: {
    label: 'Family Ride Guardian e-mail',
    item: 'guardian_live',
    channel: 'email',
    description: 'Branded e-mail sent to family contacts for Ride Guardian updates (generic hero image only).',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('riderFirstName', 'Asha', 'Rider first name'),
      v('watchUrl', 'https://coroute.example/watch#token=sample', 'Watch link'),
    ],
    defaults: {
      subject: '{{riderFirstName}} shared live ride updates with you',
      preheader: 'Open CoRoute Ride Guardian in any browser, no sign-in needed.',
      heading: 'Follow {{riderFirstName}}\'s journey',
      intro: '{{riderFirstName}} started a CoRoute ride and shared private Ride Guardian updates with you.\n\nUpdates stop automatically when the ride ends or they arrive safely.',
      buttonLabel: 'Open Ride Guardian',
      footer: 'CoRoute Ride Guardian shares updates only with the person holding this private link.',
    },
  },

  // =================================================================== 6. Ride report / journey card
  share_report_msg: {
    label: 'Ride report message',
    item: 'ride_report',
    channel: 'message',
    playNeutral: true,
    description: 'Post-ride summary share text (never includes speed or start location).',
    fields: MESSAGE_FIELDS,
    variables: [
      v('rideName', 'Nandi Hills Sunrise', 'Ride title'),
      v('distance', '128 km', 'Distance'),
      v('duration', '3 h 25 min', 'Riding duration'),
      v('link', 'https://coroute.example/trip/TRIP-AB12CD', 'Ride report link'),
    ],
    defaults: {
      text: '*{{rideName}}*\n{{distance}} · {{duration}} on CoRoute.\nRide together. Stay safe.\n{{link}}',
    },
    translations: {
      hi: {
        text: '*{{rideName}}*\nCoRoute पर {{distance}} · {{duration}}।\nसाथ राइड करें, सुरक्षित रहें।\n{{link}}',
      },
      te: {
        text: '*{{rideName}}*\nCoRoute లో {{distance}} · {{duration}}.\nకలిసి రైడ్ చేయండి, సురక్షితంగా ఉండండి.\n{{link}}',
      },
    },
  },
  share_report_image: {
    label: 'Ride report share image',
    item: 'ride_report',
    channel: 'image',
    playNeutral: true,
    description: 'Share card copy slots (no speed, start and end trimmed).',
    fields: IMAGE_FIELDS,
    variables: [
      v('title', 'Nandi Hills Sunrise', 'Card title'),
      v('factsLine', '128 km · 3 h 25 min · 5 riders', 'Selected facts'),
      v('caption', 'Clean dawn tarmac and chai stop.', 'Optional caption'),
    ],
    defaults: {
      layout: 'route_sketch',
      headline: '{{title}}',
      subline: '{{factsLine}}',
      badge: 'CoRoute',
    },
  },
  share_report_og: {
    label: 'Ride report link preview',
    item: 'ride_report',
    channel: 'og',
    playNeutral: true,
    description: 'Dynamic OG preview for shared public trip reports (route sketch trims first & last 500 m, never speed).',
    fields: OG_FIELDS,
    variables: [
      v('rideName', 'Nandi Hills Sunrise', 'Ride title'),
      v('factsLine', '128 km · 3 h 25 min', 'Distance and time'),
    ],
    defaults: {
      layout: 'report',
      title: '{{rideName}} · CoRoute ride report',
      description: '{{factsLine}}. Route sketch with start and finish trimmed for privacy.',
    },
  },
  share_report_email: {
    label: 'Ride report shared e-mail',
    item: 'ride_report',
    channel: 'email',
    lifecycle: true,
    description: 'Optional e-mail summary when sharing a finished ride report.',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('name', 'Asha', 'Rider first name'),
      v('rideName', 'Nandi Hills Sunrise', 'Ride name'),
      v('factsLine', '128 km · 3 h 25 min · 5 riders', 'Facts line'),
      v('reportUrl', 'https://coroute.example/trip/TRIP-AB12CD', 'Report link'),
    ],
    defaults: {
      subject: 'Ride report: {{rideName}}',
      preheader: '{{factsLine}} on CoRoute.',
      heading: '{{rideName}}',
      intro: 'Here is the shared CoRoute ride summary for **{{rideName}}**: {{factsLine}}.\n\nStart and finish points are omitted for privacy.',
      buttonLabel: 'View ride summary',
      footer: 'Start and end points are left off every shared summary.',
    },
  },

  // =================================================================== 7. Badges / milestones
  share_badge_msg: {
    label: 'Badge share message',
    item: 'badge_milestone',
    channel: 'message',
    playNeutral: true,
    description: 'WhatsApp / SMS text when sharing a riding milestone or badge.',
    fields: MESSAGE_FIELDS,
    variables: [
      v('badgeName', 'Dawn Patrol', 'Badge or milestone name'),
      v('milestone', '10 sunrise rides', 'Milestone detail'),
      v('link', 'https://coroute.example/get', 'App link'),
    ],
    defaults: {
      text: '*Unlocked on CoRoute: {{badgeName}}*\n{{milestone}}\nRide together. Stay safe.\n{{link}}',
    },
    translations: {
      hi: {
        text: '*CoRoute पर नया बैज: {{badgeName}}*\n{{milestone}}\nसाथ राइड करें, सुरक्षित रहें।\n{{link}}',
      },
      te: {
        text: '*CoRoute లో కొత్త బ్యాడ్జ్: {{badgeName}}*\n{{milestone}}\nకలిసి రైడ్ చేయండి, సురక్షితంగా ఉండండి.\n{{link}}',
      },
    },
  },
  share_badge_image: {
    label: 'Badge share image',
    item: 'badge_milestone',
    channel: 'image',
    playNeutral: true,
    description: 'Milestone / badge share card.',
    fields: IMAGE_FIELDS,
    variables: [
      v('badgeName', 'Dawn Patrol', 'Badge title'),
      v('milestone', '10 sunrise rides', 'Detail'),
      v('riderFirstName', 'Asha', 'Rider first name'),
    ],
    defaults: {
      layout: 'badge_milestone',
      headline: '{{badgeName}}',
      subline: '{{riderFirstName}} · {{milestone}}',
      badge: 'Milestone',
    },
  },
  share_badge_email: {
    label: 'Badge milestone e-mail',
    item: 'badge_milestone',
    channel: 'email',
    lifecycle: true,
    description: 'Optional congratulatory e-mail for a CoRoute milestone.',
    fields: SHARE_EMAIL_FIELDS,
    variables: [
      v('name', 'Asha', 'Rider first name'),
      v('badgeName', 'Dawn Patrol', 'Badge name'),
      v('milestone', '10 sunrise rides completed safely', 'Milestone description'),
      v('accountUrl', 'https://coroute.example/account', 'Profile link'),
    ],
    defaults: {
      subject: 'CoRoute milestone: {{badgeName}}',
      preheader: '{{milestone}}',
      heading: 'Well ridden, {{name}}',
      intro: 'You reached **{{badgeName}}** ({{milestone}}) on CoRoute.',
      buttonLabel: 'See your riding stats',
      footer: 'Sent because you keep milestone updates on.',
    },
  },
});

module.exports = { LANGUAGES, SHARE_KIT_DEFINITIONS };
