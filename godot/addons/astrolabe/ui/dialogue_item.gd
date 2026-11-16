extends Resource
## Converted dialogue meaning. Original text/media belongs under generated/.
@export var identity: String
@export var locale: String = "en"
@export var translation: Translation
@export var box: int = 1
@export var lines: Array[Resource] = []
@export var presentation: Resource
@export var voice: Resource
@export var owner_identity: String
@export var completion_model: String
@export var completion_normal: int = -1
@export var allow_skip: bool = true
## Choices drawn after the last body row (0056dd50); empty for ordinary items.
@export var answers: Array[Resource] = []
## The voice's speech animation (lip sync, 0041e4c0): timeline entries per
## second, last valid index, the channels it drives and one code triple per
## index. Empty when the voice has none.
@export var speech_rate: int = 0
@export var speech_frame_limit: int = -1
@export var speech_channels: PackedByteArray = PackedByteArray()
@export var speech_codes: PackedByteArray = PackedByteArray()

func lines_per_page() -> int:
    return 2 if box in [3, 4] else 6

func message(key: StringName) -> String:
    # A selected locale owns a whole bundle, including voice and timing. Native
    # TranslationServer handles a supported locale; a missing locale falls back
    # to this bundle's English Translation without changing the game's locale.
    var translated: String = TranslationServer.translate(key)
    return str(translation.get_message(key)) if translated == str(key) and translation != null else translated
