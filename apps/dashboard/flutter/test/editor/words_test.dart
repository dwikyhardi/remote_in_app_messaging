import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_flutter/rules/words.dart';

void main() {
  test('a path reads like the form', () {
    const labels = {
      'id': 'Id',
      'layout': 'Layout',
      'frequency': 'How often',
      'frequency.maxImpressions': 'How often: show at most (times)',
      'trigger.delayMs': 'When it shows: wait first (milliseconds)',
      'targeting.roles': 'Who sees it: roles',
      'targeting.roles[1]': 'Who sees it: roles, number 2',
      'targeting.rules[0].values':
          'Who sees it, your own rules, number 1: values',
      'trigger.eventParamsMatch.plan':
          'When it shows, only when the event has these details: "plan"',
      'variants': 'Variants',
      'variants[0]': 'Variant 1',
      'variants[1].weight': 'Variant 2: weight',
      'variants[0].content': 'Variant 1: content',
      'variants[0].content.title': 'Variant 1: title',
      'variants[0].content.primaryCta.label':
          'Variant 1, first button: text on the button',
      'variants[0].content.style.titleStyle.fontSize':
          'Variant 1, look, title text: text size',
    };
    labels.forEach((path, label) => expect(fieldLabel(path), label));
  });

  test('a path the form does not know stays as it is', () {
    for (final path in [
      '',
      '[0]',
      'campaign',
      'messages[3]',
      'campaign.name',
      'layout.name',
      'frequency.campaign',
      'variants[0].content.campaignId',
      'variants[0].content.style.titleStyle.shadow[1]',
    ]) {
      expect(fieldLabel(path), path);
    }
  });

  test('a field says when it does nothing', () {
    const off = 'No effect: the close button is off, see Basics.';
    const hidden = {
      'style': {'showCloseButton': false},
    };
    for (final (field, message, content, why) in [
      ('style.showCloseButton', <String, dynamic>{}, hidden, null),
      ('style.showCloseButton', {'showCloseButton': false}, hidden, off),
      ('style.showCloseButton', {'layout': 'image_only_modal'}, hidden, null),
      ('style.closeIconColor', {'showCloseButton': false}, hidden, off),
      (
        'style.closeIconColor',
        <String, dynamic>{},
        hidden,
        'No effect: the close button of this variant is off.',
      ),
      ('style.closeIconColor', <String, dynamic>{}, null, null),
      ('primaryCta.style.minimumSize', <String, dynamic>{}, hidden, null),
      (
        'primaryCta.style.minimumSize',
        <String, dynamic>{},
        {
          'style': {
            'ctaMinimumSize': {'height': 50},
          },
        },
        'No effect: buttons follow "Smallest size of every button".',
      ),
    ]) {
      expect(whyNoEffect(field, message, content), why, reason: field);
    }
  });
}
