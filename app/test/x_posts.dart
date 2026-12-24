// Made-up posts on X, in the shape FxTwitter answers in.

import 'dart:convert';

import 'package:tomevoice_spike/x_thread.dart';

Map<String, Object?> post(String id, String text, {
  String by = 'ada',
  String name = 'Ada Field',
  String? to,
  List<Object?> photos = const [],
  List<Object?> videos = const [],
  Map<String, Object?>? quote,
  Map<String, Object?>? card,
  Map<String, Object?>? article,
}) => {
      'type': 'status',
      'id': id,
      'text': text,
      'author': {'name': name, 'screen_name': by, 'avatar_url': 'https://pbs.twimg.com/profile_images/1/a_200x200.jpg'},
      'media': {'photos': photos, 'videos': videos},
      if (quote != null) 'quote': quote,
      if (card != null) 'card': card,
      if (article != null) 'article': article,
      if (to != null) 'replying_to': {'status': to},
      'lang': 'en',
      'created_timestamp': 1766500000,
    };

String answer(Map<String, Object?> asked, List<Object?> thread) => jsonEncode({'code': 200, 'status': asked, 'thread': thread});

XThread threadOf(List<Map<String, Object?>> posts, [int asked = 0]) =>
    readXThread(answer(posts[asked], posts), posts[asked]['id']! as String)!;
