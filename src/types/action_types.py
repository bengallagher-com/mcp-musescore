"""TypedDict definitions for MuseScore MCP action sequences.

These types are the one list of the steps processSequence takes: the tool's
schema and description, the bars it turns into positions, and the checks on the
plugin and the mock all come from them.
"""

from typing import (
    Any,
    Callable,
    Dict,
    List,
    Literal,
    NotRequired,
    Tuple,
    TypedDict,
    cast,
    get_args,
    get_origin,
    get_type_hints,
    is_typeddict,
)

from ..bars import Bar


class getScoreAction(TypedDict):
    action: Literal["getScore"]
    params: Dict[str, Any]


class addNoteParams(TypedDict):
    pitch: int
    duration: Dict[Literal["numerator", "denominator"], int]
    advanceCursorAfterAction: bool
    addToChord: NotRequired[bool]
    voice: NotRequired[int]
    tpc: NotRequired[int]
    spelling: NotRequired[str]


class addNoteAction(TypedDict):
    action: Literal["addNote"]
    params: addNoteParams


class addRestParams(TypedDict):
    duration: Dict[Literal["numerator", "denominator"], int]
    advanceCursorAfterAction: bool
    voice: NotRequired[int]


class addRestAction(TypedDict):
    action: Literal["addRest"]
    params: addRestParams


class addTupletParams(TypedDict):
    duration: Dict[Literal["numerator", "denominator"], int]
    ratio: Dict[Literal["numerator", "denominator"], int]
    advanceCursorAfterAction: bool
    voice: NotRequired[int]


class addTupletAction(TypedDict):
    action: Literal["addTuplet"]
    params: addTupletParams


class addTieParams(TypedDict):
    pitches: NotRequired[List[int]]


class addTieAction(TypedDict):
    action: Literal["addTie"]
    params: addTieParams


class addTiedNoteParams(TypedDict):
    duration: Dict[Literal["numerator", "denominator"], int]
    advanceCursorAfterAction: bool
    pitches: NotRequired[List[int]]
    extraPitches: NotRequired[List[int]]
    voice: NotRequired[int]


class addTiedNoteAction(TypedDict):
    action: Literal["addTiedNote"]
    params: addTiedNoteParams


class addLyricsParams(TypedDict):
    lyrics: List[str]
    verse: int


class addLyricsAction(TypedDict):
    action: Literal["addLyrics"]
    params: addLyricsParams


class addDynamicParams(TypedDict):
    dynamic: str


class addDynamicAction(TypedDict):
    action: Literal["addDynamic"]
    params: addDynamicParams


class addHairpinParams(TypedDict):
    hairpin: Literal["crescendo", "diminuendo"]


class addHairpinAction(TypedDict):
    action: Literal["addHairpin"]
    params: addHairpinParams


class setClefParams(TypedDict):
    clef: Literal[
        "treble",
        "treble_8vb",
        "treble_8va",
        "bass",
        "bass_8vb",
        "bass_8va",
        "alto",
        "tenor",
        "soprano",
        "mezzo_soprano",
        "baritone",
        "percussion",
        "tab",
    ]


class setClefAction(TypedDict):
    action: Literal["setClef"]
    params: setClefParams


class setKeySignatureParams(TypedDict):
    fifths: int
    mode: NotRequired[Literal["major", "minor"]]


class setKeySignatureAction(TypedDict):
    action: Literal["setKeySignature"]
    params: setKeySignatureParams


class getKeySignatureAction(TypedDict):
    action: Literal["getKeySignature"]
    params: Dict[str, Any]



class addTremoloParams(TypedDict):
    slashes: int
    kind: NotRequired[Literal["single", "double", "triple", "fingered", "unmeasured"]]


class addTremoloAction(TypedDict):
    action: Literal["addTremolo"]
    params: addTremoloParams


class editNoteParams(TypedDict):
    pitch: NotRequired[int]
    duration: NotRequired[Dict[Literal["numerator", "denominator"], int]]


class editNoteAction(TypedDict):
    action: Literal["editNote"]
    params: editNoteParams


class transposeSelectedNotesParams(TypedDict):
    semitones: int


class transposeSelectedNotesAction(TypedDict):
    action: Literal["transposeSelectedNotes"]
    params: transposeSelectedNotesParams


class addInstrumentParams(TypedDict):
    instrumentId: str


class addInstrumentAction(TypedDict):
    action: Literal["addInstrument"]
    params: addInstrumentParams


class getStaffMetadataParams(TypedDict):
    staff: int


class getStaffMetadataAction(TypedDict):
    action: Literal["getStaffMetadata"]
    params: getStaffMetadataParams


class setStaffVisibilityParams(TypedDict):
    staff: int
    visible: bool


class setStaffVisibilityAction(TypedDict):
    action: Literal["setStaffVisibility"]
    params: setStaffVisibilityParams


class listPartsAction(TypedDict):
    action: Literal["listParts"]
    params: Dict[str, Any]


class appendMeasureAction(TypedDict):
    action: Literal["appendMeasure"]
    params: Dict[str, Any]


class deleteSelectionAction(TypedDict):
    action: Literal["deleteSelection"]
    params: Dict[str, Any]


class getCursorInfoAction(TypedDict):
    action: Literal["getCursorInfo"]
    params: Dict[str, Any]


class goToMeasureParams(TypedDict):
    measure: Bar


class goToMeasureAction(TypedDict):
    action: Literal["goToMeasure"]
    params: goToMeasureParams


class nextElementAction(TypedDict):
    action: Literal["nextElement"]
    params: Dict[str, Any]


class prevElementAction(TypedDict):
    action: Literal["prevElement"]
    params: Dict[str, Any]


class selectCurrentMeasureAction(TypedDict):
    action: Literal["selectCurrentMeasure"]
    params: Dict[str, Any]


class insertMeasureAction(TypedDict):
    action: Literal["insertMeasure"]
    params: Dict[str, Any]


class goToFinalMeasureAction(TypedDict):
    action: Literal["goToFinalMeasure"]
    params: Dict[str, Any]


class goToBeginningOfScoreAction(TypedDict):
    action: Literal["goToBeginningOfScore"]
    params: Dict[str, Any]


class setTimeSignatureParams(TypedDict):
    numerator: int
    denominator: int


class setTimeSignatureAction(TypedDict):
    action: Literal["setTimeSignature"]
    params: setTimeSignatureParams


class nextStaffAction(TypedDict):
    action: Literal["nextStaff"]
    params: Dict[str, Any]


class prevStaffAction(TypedDict):
    action: Literal["prevStaff"]
    params: Dict[str, Any]


class setTempoParams(TypedDict):
    bpm: NotRequired[float]
    measure: NotRequired[Bar]
    text: NotRequired[str]
    beatUnit: NotRequired[str]


class setTempoAction(TypedDict):
    action: Literal["setTempo"]
    params: setTempoParams


class measureRangeParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]


class selectMeasuresAction(TypedDict):
    action: Literal["selectMeasures"]
    params: measureRangeParams


class deleteMeasuresParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]


class deleteMeasuresAction(TypedDict):
    action: Literal["deleteMeasures"]
    params: deleteMeasuresParams


class setRepeatBarlinesParams(TypedDict):
    startMeasure: Bar
    endMeasure: Bar
    playCount: NotRequired[int]
    clear: NotRequired[bool]


class setRepeatBarlinesAction(TypedDict):
    action: Literal["setRepeatBarlines"]
    params: setRepeatBarlinesParams


class addVoltaParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    endings: NotRequired[List[int]]
    text: NotRequired[str]


class addVoltaAction(TypedDict):
    action: Literal["addVolta"]
    params: addVoltaParams


class colorRangeParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    startBeat: NotRequired[float]
    endBeat: NotRequired[float]
    color: str
    voices: NotRequired[List[int]]


class colorRangeAction(TypedDict):
    action: Literal["colorRange"]
    params: colorRangeParams


class setStyleParams(TypedDict):
    key: str
    value: Any


class setStyleAction(TypedDict):
    action: Literal["setStyle"]
    params: setStyleParams


class getLayoutParams(TypedDict):
    keys: NotRequired[List[str]]


class getLayoutAction(TypedDict):
    action: Literal["getLayout"]
    params: getLayoutParams


class setLayoutParams(TypedDict):
    styles: Dict[str, Any]


class setLayoutAction(TypedDict):
    action: Literal["setLayout"]
    params: setLayoutParams


class addRehearsalMarkParams(TypedDict):
    measure: Bar
    text: str


class addRehearsalMarkAction(TypedDict):
    action: Literal["addRehearsalMark"]
    params: addRehearsalMarkParams


class addMarkerParams(TypedDict):
    measure: Bar
    marker: Literal[
        "segno",
        "coda",
        "to_coda",
        "to_coda_symbol",
        "fine",
        "dc",
        "dc_al_fine",
        "dc_al_coda",
        "ds",
        "ds_al_fine",
        "ds_al_coda",
    ]


class addMarkerAction(TypedDict):
    action: Literal["addMarker"]
    params: addMarkerParams


class setChordSymbolParams(TypedDict):
    measure: Bar
    chord: str
    beat: NotRequired[float]
    staff: NotRequired[int]


class setChordSymbolAction(TypedDict):
    action: Literal["setChordSymbol"]
    params: setChordSymbolParams


class moveChordSymbolParams(TypedDict):
    measure: Bar
    toMeasure: Bar
    beat: NotRequired[float]
    toBeat: NotRequired[float]
    staff: NotRequired[int]


class moveChordSymbolAction(TypedDict):
    action: Literal["moveChordSymbol"]
    params: moveChordSymbolParams


class addBreakParams(TypedDict):
    measure: Bar
    kind: NotRequired[Literal["line", "page", "section"]]


class addBreakAction(TypedDict):
    action: Literal["addBreak"]
    params: addBreakParams


class setMeasuresPerSystemParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    perSystem: int
    method: NotRequired[Literal["locks", "breaks"]]


class setMeasuresPerSystemAction(TypedDict):
    action: Literal["setMeasuresPerSystem"]
    params: setMeasuresPerSystemParams


ElementKind = Literal[
    "chord_symbols",
    "dynamics",
    "hairpins",
    "clefs",
    "key_signatures",
    "lyrics",
    "markers",
    "jumps",
    "texts",
    "labels",
    "rehearsal_marks",
    "tempo",
]


class findElementsParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    kinds: NotRequired[List[ElementKind]]
    beat: NotRequired[float]
    contains: NotRequired[str]
    exact: NotRequired[bool]


class findElementsAction(TypedDict):
    action: Literal["findElements"]
    params: findElementsParams


class setPropertiesParams(findElementsParams):
    placement: NotRequired[Literal["above", "below"]]
    align: NotRequired[Literal["left", "center", "right"]]
    fontSize: NotRequired[float]
    offset: NotRequired[List[float]]
    moveBy: NotRequired[List[float]]
    reset: NotRequired[
        List[Literal["placement", "align", "fontSize", "offset"]]
    ]


class setPropertiesAction(TypedDict):
    action: Literal["setProperties"]
    params: setPropertiesParams


class setMeasureStretchParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    stretch: float


class setMeasureStretchAction(TypedDict):
    action: Literal["setMeasureStretch"]
    params: setMeasureStretchParams


AnnotationKind = Literal[
    "dynamics",
    "hairpins",
    "clefs",
    "key_signatures",
    "lyrics",
    "texts",
    "labels",
    "rehearsal_marks",
    "tempo",
    "voltas",
    "markers",
    "jumps",
    "chord_symbols",
    "breaks",
]


class removeAnnotationsParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    kinds: NotRequired[List[AnnotationKind]]
    contains: NotRequired[str]
    exact: NotRequired[bool]
    beat: NotRequired[float]


class removeAnnotationsAction(TypedDict):
    action: Literal["removeAnnotations"]
    params: removeAnnotationsParams


class removePartsParams(TypedDict):
    keepStaves: List[int]


class removePartsAction(TypedDict):
    action: Literal["removeParts"]
    params: removePartsParams


class addHighlightParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    startBeat: NotRequired[float]
    endBeat: NotRequired[float]
    color: NotRequired[str]


class addHighlightAction(TypedDict):
    action: Literal["addHighlight"]
    params: addHighlightParams


class addLabelParams(TypedDict):
    measure: Bar
    text: str
    staff: NotRequired[int]
    background: NotRequired[str]
    border: NotRequired[str]


class addLabelAction(TypedDict):
    action: Literal["addLabel"]
    params: addLabelParams


class clearHighlightsParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    kinds: NotRequired[
        List[Literal["highlights", "notes", "markings", "labels"]]
    ]


class clearHighlightsAction(TypedDict):
    action: Literal["clearHighlights"]
    params: clearHighlightsParams


class highlightNotesParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    startBeat: NotRequired[float]
    endBeat: NotRequired[float]
    pitches: NotRequired[List[int]]
    color: NotRequired[str]


class highlightNotesAction(TypedDict):
    action: Literal["highlightNotes"]
    params: highlightNotesParams


class highlightMarkingsParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    types: NotRequired[List[str]]
    color: NotRequired[str]
    clear: NotRequired[bool]


class highlightMarkingsAction(TypedDict):
    action: Literal["highlightMarkings"]
    params: highlightMarkingsParams


class highlightSymbolsParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    kinds: NotRequired[
        List[Literal["time_signatures", "repeat_barlines", "measure_repeats"]]
    ]
    mode: NotRequired[Literal["highlight", "color"]]
    color: NotRequired[str]
    clear: NotRequired[bool]


class highlightSymbolsAction(TypedDict):
    action: Literal["highlightSymbols"]
    params: highlightSymbolsParams


class setMeasureNumberingParams(TypedDict):
    measure: Bar
    addToNumber: NotRequired[int]
    excludeFromCount: NotRequired[bool]


class setMeasureNumberingAction(TypedDict):
    action: Literal["setMeasureNumbering"]
    params: setMeasureNumberingParams


class numberAsPlayedParams(TypedDict):
    exclude: NotRequired[List[Bar]]
    reset: NotRequired[bool]


class numberAsPlayedAction(TypedDict):
    action: Literal["numberAsPlayed"]
    params: numberAsPlayedParams


class addTextParams(TypedDict):
    measure: Bar
    text: str
    staff: NotRequired[int]
    beat: NotRequired[float]
    fontSize: NotRequired[float]
    italic: NotRequired[bool]
    bold: NotRequired[bool]
    color: NotRequired[str]
    placement: NotRequired[Literal["above", "below"]]
    kind: NotRequired[
        Literal[
            "staff",
            "expression",
            "system",
            "fingering",
            "sticking",
            "playing_technique",
            "figured_bass",
        ]
    ]


class addTextAction(TypedDict):
    action: Literal["addText"]
    params: addTextParams


class addArticulationParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    startBeat: NotRequired[float]
    endBeat: NotRequired[float]
    pitches: NotRequired[List[int]]
    symbol: Literal[
        "half_open",
        "open",
        "closed",
        "accent",
        "marcato",
        "staccato",
        "staccatissimo",
        "tenuto",
        "portato",
        "sforzato",
        "up_bow",
        "down_bow",
        "snap_pizzicato",
        "harmonic",
    ]


class addArticulationAction(TypedDict):
    action: Literal["addArticulation"]
    params: addArticulationParams


class removeArticulationsParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    pitches: NotRequired[List[int]]
    symbols: NotRequired[List[str]]


class removeArticulationsAction(TypedDict):
    action: Literal["removeArticulations"]
    params: removeArticulationsParams


class ghostNotesParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    pitches: NotRequired[List[int]]
    mode: NotRequired[Literal["list", "remove"]]


class ghostNotesAction(TypedDict):
    action: Literal["ghostNotes"]
    params: ghostNotesParams


class SectionCount(TypedDict):
    measure: Bar
    text: str


class addSectionCountsParams(TypedDict):
    counts: List[SectionCount]
    mode: NotRequired[Literal["label", "beside"]]
    color: NotRequired[str]
    fontSize: NotRequired[float]
    gap: NotRequired[float]
    clear: NotRequired[bool]
    clearAll: NotRequired[bool]


class addSectionCountsAction(TypedDict):
    action: Literal["addSectionCounts"]
    params: addSectionCountsParams


class beamOverRestsParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]
    clear: NotRequired[bool]


class beamOverRestsAction(TypedDict):
    action: Literal["beamOverRests"]
    params: beamOverRestsParams


class addSlurParams(TypedDict):
    startMeasure: NotRequired[Bar]
    endMeasure: NotRequired[Bar]
    startStaff: NotRequired[int]
    endStaff: NotRequired[int]


class addSlurAction(TypedDict):
    action: Literal["addSlur"]
    params: addSlurParams


class addOrnamentParams(TypedDict):
    ornament: Literal[
        "trill",
        "short_trill",
        "long_trill",
        "mordent",
        "inverted_mordent",
        "upper_mordent",
        "lower_mordent",
        "turn",
        "inverted_turn",
        "turn_slash",
        "shake",
        "haydn",
        "tremblement",
    ]


class addOrnamentAction(TypedDict):
    action: Literal["addOrnament"]
    params: addOrnamentParams


class setNoteHeadTypeParams(TypedDict):
    headType: Literal[
        "normal",
        "cross",
        "x",
        "plus",
        "xcircle",
        "withx",
        "diamond",
        "large_diamond",
        "triangle",
        "triangle_up",
        "triangle_down",
        "slash",
        "slashed1",
        "slashed2",
        "square",
        "circle",
        "heavy_x",
        "rectangle",
        "sol",
        "la",
        "fa",
        "mi",
        "do",
        "re",
        "ti",
        "none",
    ]


class setNoteHeadTypeAction(TypedDict):
    action: Literal["setNoteHeadType"]
    params: setNoteHeadTypeParams


class setBarlineParams(TypedDict):
    measure: Bar
    barlineType: Literal[
        "normal",
        "double",
        "final",
        "start_repeat",
        "end_repeat",
        "end_start_repeat",
        "dashed",
        "dotted",
        "heavy",
        "double_heavy",
        "reverse_end",
    ]


class setBarlineAction(TypedDict):
    action: Literal["setBarline"]
    params: setBarlineParams


class addPedalParams(TypedDict):
    pedalType: Literal["sustain", "sostenuto", "una_corda"]
    startMeasure: NotRequired[Bar]
    endMeasure: NotRequired[Bar]
    staff: NotRequired[int]


class addPedalAction(TypedDict):
    action: Literal["addPedal"]
    params: addPedalParams


class addOttavaParams(TypedDict):
    ottava: Literal["8va", "8vb", "15ma", "15mb", "22ma", "22mb"]
    startMeasure: NotRequired[Bar]
    endMeasure: NotRequired[Bar]
    staff: NotRequired[int]


class addOttavaAction(TypedDict):
    action: Literal["addOttava"]
    params: addOttavaParams


class addArpeggioParams(TypedDict):
    kind: Literal[
        "normal",
        "up",
        "down",
        "bracket",
        "up_straight",
        "down_straight",
        "up_down",
        "down_up",
    ]


class addArpeggioAction(TypedDict):
    action: Literal["addArpeggio"]
    params: addArpeggioParams


class addFermataParams(TypedDict):
    kind: Literal["normal", "short", "long", "very_long", "above", "below"]
    placement: NotRequired[Literal["above", "below"]]


class addFermataAction(TypedDict):
    action: Literal["addFermata"]
    params: addFermataParams


class addGraceNoteParams(TypedDict):
    pitch: NotRequired[int]
    kind: NotRequired[
        Literal[
            "acciaccatura",
            "appoggiatura",
            "grace4",
            "grace16",
            "grace32",
            "grace8_after",
            "grace16_after",
            "grace32_after",
        ]
    ]
    slash: NotRequired[bool]


class addGraceNoteAction(TypedDict):
    action: Literal["addGraceNote"]
    params: addGraceNoteParams


class setGhostNoteParams(TypedDict):
    ghost: NotRequired[bool]


class setGhostNoteAction(TypedDict):
    action: Literal["setGhostNote"]
    params: setGhostNoteParams


class respellNotesParams(TypedDict):
    mode: NotRequired[Literal["auto", "sharps", "flats"]]


class respellNotesAction(TypedDict):
    action: Literal["respellNotes"]
    params: respellNotesParams


class redoAction(TypedDict):
    action: Literal["redo"]
    params: Dict[str, Any]


class addGradualTempoChangeParams(TypedDict):
    startMeasure: Bar
    endMeasure: NotRequired[Bar]
    text: NotRequired[str]
    staff: NotRequired[int]


class addGradualTempoChangeAction(TypedDict):
    action: Literal["addGradualTempoChange"]
    params: addGradualTempoChangeParams


ActionSequence = List[
    getScoreAction
    | addNoteAction
    | addTieAction
    | addTiedNoteAction
    | addRestAction
    | addTupletAction
    | addLyricsAction
    | addDynamicAction
    | addHairpinAction
    | setClefAction
    | setKeySignatureAction
    | getKeySignatureAction
    | addTremoloAction
    | editNoteAction
    | transposeSelectedNotesAction
    | addInstrumentAction
    | getStaffMetadataAction
    | setStaffVisibilityAction
    | listPartsAction
    | appendMeasureAction
    | deleteSelectionAction
    | getCursorInfoAction
    | goToMeasureAction
    | nextElementAction
    | prevElementAction
    | selectCurrentMeasureAction
    | insertMeasureAction
    | goToFinalMeasureAction
    | goToBeginningOfScoreAction
    | setTimeSignatureAction
    | nextStaffAction
    | prevStaffAction
    | setTempoAction
    | selectMeasuresAction
    | deleteMeasuresAction
    | setRepeatBarlinesAction
    | addVoltaAction
    | colorRangeAction
    | setStyleAction
    | getLayoutAction
    | setLayoutAction
    | addRehearsalMarkAction
    | addMarkerAction
    | setChordSymbolAction
    | moveChordSymbolAction
    | addBreakAction
    | setMeasuresPerSystemAction
    | findElementsAction
    | setPropertiesAction
    | setMeasureStretchAction
    | removeAnnotationsAction
    | removePartsAction
    | addHighlightAction
    | addLabelAction
    | clearHighlightsAction
    | highlightNotesAction
    | highlightMarkingsAction
    | highlightSymbolsAction
    | setMeasureNumberingAction
    | numberAsPlayedAction
    | addTextAction
    | addArticulationAction
    | removeArticulationsAction
    | ghostNotesAction
    | beamOverRestsAction
    | addSlurAction
    | addOrnamentAction
    | setNoteHeadTypeAction
    | setBarlineAction
    | addPedalAction
    | addOttavaAction
    | addArpeggioAction
    | addFermataAction
    | addGraceNoteAction
    | setGhostNoteAction
    | respellNotesAction
    | redoAction
    | addGradualTempoChangeAction
    | addSectionCountsAction
]


def _step_params(step: type) -> Tuple[str, object]:
    hints = get_type_hints(step)
    return get_args(hints["action"])[0], hints["params"]


SEQUENCE_STEPS: Dict[str, object] = dict(
    _step_params(step) for step in get_args(get_args(ActionSequence)[0])
)
"""Each step's action name and the type of its params."""


def with_positions(
    value: object, kind: object, position: Callable[[Bar], int]
) -> object:
    """Copy a step's params, turning every value typed Bar into a position.

    Args:
        value (object): The params, or a value inside them.
        kind (object): The value's type, from SEQUENCE_STEPS.
        position (Callable[[Bar], int]): Turns a bar as printed into a position.

    Returns:
        value (object): A copy with the bars as positions; other values as they
            were.
    """
    if value is None:
        return value
    if kind == Bar:
        return position(cast(Bar, value))
    if get_origin(kind) in (list, List) and isinstance(value, list):
        (item,) = get_args(kind)
        return [with_positions(v, item, position) for v in value]
    if is_typeddict(kind) and isinstance(value, dict):
        fields = get_type_hints(kind)
        return {
            k: with_positions(v, fields[k], position) if k in fields else v
            for k, v in value.items()
        }
    return value
