import unittest
from wayu_frontend import phonemes, tokens
class FrontendTests(unittest.TestCase):
    def test_greeting_preserves_tones(self):
        self.assertEqual(phonemes('สวัสดีค่ะ สบายดีไหมคะ?'), 'sa˩wat˩diː→kʰa↘ sa˩baːj→diː→maj↓kʰa↗ ?')
    def test_numbers_are_spoken(self):
        self.assertEqual(phonemes('ราคา 250 บาท'), phonemes('ราคา สองร้อยห้าสิบ บาท'))
    def test_english_is_not_lost(self):
        self.assertIn('ɡɹˈæb', phonemes('เรียก Grab'))
    def test_unknown_name_is_spelled_without_losing_surrounding_speech(self):
        self.assertEqual(phonemes('ไป Zoqsky เวลา 18:35 น.'),
                         phonemes('ไป แซด โอ คิว เอส เค วาย เวลา สิบแปดนาฬิกาสามสิบห้านาที'))
        self.assertEqual(phonemes('สวัสดี xyzqqzz'),
                         phonemes('สวัสดี เอ็กซ์ วาย แซด คิว คิว แซด แซด'))
        self.assertEqual(phonemes('เรียก Grab Zoqsky 20 หรือ 30 วัน'),
                         phonemes('เรียก Grab แซด โอ คิว เอส เค วาย 20 หรือ 30 วัน'))

    def test_names_are_words_without_disturbing_clock_or_thai(self):
        for name, spoken in [('Suski', 'sus.kiː'), ('Zokski', 'zɔk.skiː'),
                             ('Zhasmin', 'ʒas.min'), ('Soosky', 'suːs.kiː'), ('Sokori', 'sɔ.kɔ.riː')]:
            with self.subTest(name=name):
                self.assertEqual(phonemes('โรงแรม ' + name + ' เวลา 18:35 น.'),
                                 phonemes('โรงแรม') + ' ' + spoken + ' ' + phonemes('เวลา 18:35 น.'))
        self.assertIn('sus.kiː zɔk.skiː', phonemes('โรงแรม Suski Zokski'))

    def test_codes_and_initials_are_not_guessed_as_names(self):
        self.assertEqual(phonemes('SUSKI'), phonemes('เอส ยู เอส เค ไอ'))
        self.assertNotEqual(tokens('SUSKI'), tokens('Suski'))
        self.assertIn(phonemes('12'), phonemes('ห้อง B12'))
        self.assertEqual(phonemes('BKK'), phonemes('บี เค เค'))

    def test_spelling_is_case_insensitive_and_bounded(self):
        self.assertEqual(tokens('ZOQSKY'), tokens('zoqsky'))
        self.assertTrue(all(tokens(c)[1:-1] for c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'))
        with self.assertRaises(OverflowError): tokens('z' * 180)

    def test_unsupported_letters_are_not_silently_removed(self):
        with self.assertRaises(ValueError): phonemes('สวัสดี Ж')
    def test_bounds(self):
        with self.assertRaises(ValueError): tokens('x'*2001)
    def test_sentinels(self):
        ids=tokens('ขอบคุณครับ');self.assertEqual((ids[0],ids[-1]),(0,0));self.assertGreater(len(ids),5)
if __name__=='__main__': unittest.main()
