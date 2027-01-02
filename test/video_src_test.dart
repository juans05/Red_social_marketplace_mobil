import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/social.dart';

void main() {
  test('los videos de Cloudinary se piden a 720p y los demás quedan igual', () {
    const base = 'https://res.cloudinary.com/x/video/upload';
    expect(videoSrc('$base/q_auto,vc_auto/v1/a.mp4'), '$base/q_auto,vc_auto,w_1280,h_1280,c_limit/v1/a.mp4');
    expect(videoSrc('$base/q_auto/samples/dog.mp4'), '$base/q_auto,w_1280,h_1280,c_limit/samples/dog.mp4');
    expect(videoSrc('https://otro.com/a.mp4'), 'https://otro.com/a.mp4');
  });
}
