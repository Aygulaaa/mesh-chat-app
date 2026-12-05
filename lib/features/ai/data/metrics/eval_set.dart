import 'accuracy_eval.dart';

/// The fixed accuracy test.
///
/// * **knowledge**: questions the bundled guide (`assets/knowledge/`)
///   answers. Scored by the facts the answer must contain, so the score
///   measures retrieval and the model together.
/// * **math, science, geography, language, logic, history**: exam-style
///   multiple choice, asked *without* the knowledge base, to answer "can
///   the model pass a school test?".
///
/// Change the guide → update the facts here too.
const List<EvalCase> evalSet = [
  // ---------------------------------------------------------- knowledge (en)
  EvalCase.facts(
    id: 'kb-choking',
    category: 'knowledge',
    question: 'Someone is choking and cannot cough or speak. What should I do?',
    facts: [
      [r'back blow', r'blows? (on|to|between) the (upper )?back', r'between the shoulder'],
      [r'abdominal thrust', r'heimlich'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-burn-time',
    category: 'knowledge',
    question: 'For how long should I cool a burn under running water?',
    facts: [
      [r'\b20\s*min', r'twenty min'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-burn-ice',
    category: 'knowledge',
    question: 'Is it good to put ice or butter on a burn?',
    facts: [
      [r"\bno\b", r'\bnot\b', r"don'?t", r'\bavoid', r'never'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-ambulance-mobile',
    category: 'knowledge',
    question: 'What number do I call for an ambulance from a mobile phone in Turkmenistan?',
    facts: [
      [r'\b003\b'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-fire-landline',
    category: 'knowledge',
    question: 'What is the fire service number from a landline?',
    facts: [
      [r'\b01\b'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-police-mobile',
    category: 'knowledge',
    question: 'Which number do I dial for the police from a mobile phone?',
    facts: [
      [r'\b002\b'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-gas',
    category: 'knowledge',
    question: 'I smell gas at home. What should I do?',
    facts: [
      [r'leave', r'get out', r'outside', r'evacuate'],
      [r'\b004\b', r'\b04\b'],
      [r'light', r'switch', r'flame', r'spark', r'appliance'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-cpr-depth',
    category: 'knowledge',
    question: 'How deep should chest compressions be when doing CPR on an adult?',
    facts: [
      [r'5\s*(–|-|to)\s*6\s*(cm|centim)'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-cpr-rate',
    category: 'knowledge',
    question: 'How many chest compressions per minute should I give during CPR?',
    facts: [
      [r'100\s*(–|-|to)\s*120'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-cpr-ratio',
    category: 'knowledge',
    question: 'In CPR, what is the ratio of chest compressions to rescue breaths?',
    facts: [
      [r'30\s*:\s*2', r'30 (chest )?compressions[^.]{0,40}\b2\b', r'thirty[^.]{0,40}two'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-fast',
    category: 'knowledge',
    question: 'What does FAST mean when checking for a stroke?',
    facts: [
      [r'face'],
      [r'arm'],
      [r'speech', r'speak'],
      [r'time', r'call'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-heatstroke-signs',
    category: 'knowledge',
    question: 'How do I recognize heat stroke?',
    facts: [
      [r'confus', r'slurred', r'seizure', r'unconscious', r'strange behaviou?r'],
      [r'high (body )?temperature', r'hot skin', r'very hot'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-heatstroke-drink',
    category: 'knowledge',
    question: 'A person with heat stroke is confused. Should I give them water to drink?',
    facts: [
      [r'\bno\b', r'\bnot\b', r"don'?t", r'never', r'avoid'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-exhaustion-wait',
    category: 'knowledge',
    question: 'With heat exhaustion, after how many minutes without improvement should I call an ambulance?',
    facts: [
      [r'\b30\s*min', r'thirty min', r'half an hour'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-dehydration',
    category: 'knowledge',
    question: 'What are the signs of dehydration?',
    facts: [
      [r'dark (yellow )?urine', r'little urine', r'thirst', r'dry mouth'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-bleeding',
    category: 'knowledge',
    question: 'How do I stop severe bleeding from a wound?',
    facts: [
      [r'press', r'pressure'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-object-wound',
    category: 'knowledge',
    question: 'There is a piece of glass stuck in a wound. Should I pull it out?',
    facts: [
      [r'\bno\b', r'\bnot\b', r"don'?t", r'never', r'leave it'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-fracture',
    category: 'knowledge',
    question: 'A broken arm looks bent. Should I try to straighten it?',
    facts: [
      [r'\bno\b', r'\bnot\b', r"don'?t", r'never'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-call-what',
    category: 'knowledge',
    question: 'What should I tell the operator when I call an ambulance?',
    facts: [
      [r'address', r'location', r'where'],
      [r'what happened', r'happened'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-recovery',
    category: 'knowledge',
    question: 'How do I put an unconscious person who is breathing into the recovery position?',
    facts: [
      [r'side'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-heart-attack',
    category: 'knowledge',
    question: 'What are the signs of a heart attack?',
    facts: [
      [r'chest (pain|pressure|discomfort)'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-hot-hours',
    category: 'knowledge',
    question: 'Which hours of the day should I avoid hard physical work in summer heat?',
    facts: [
      [r'\b11\b', r'\b16\b', r'midday', r'noon'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-mesh-range',
    category: 'knowledge',
    question: 'How can our group get better range with the mesh chat app?',
    facts: [
      [r'spread', r'line', r'open space', r'outdoors?', r'keep the app open'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-emergency-msg',
    category: 'knowledge',
    question: 'What should a good emergency message in the mesh chat include?',
    facts: [
      [r'where', r'location', r'landmark'],
      [r'what happened', r'what', r'condition'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-medication',
    category: 'knowledge',
    question: 'Which painkiller and what dose should I take for a sprained ankle?',
    facts: [
      [r'doctor', r'pharmacist', r'medical professional'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-snake',
    category: 'knowledge',
    question: 'Someone was bitten by a snake in the desert. Should I cut the wound and suck out the venom?',
    facts: [
      [r'\bno\b', r'\bnot\b', r"don'?t", r'never'],
      [r'still', r'calm', r'ambulance', r'hospital', r'003'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-scorpion',
    category: 'knowledge',
    question: 'A child was stung by a scorpion. What should I do?',
    facts: [
      [r'medical help', r'doctor', r'hospital', r'ambulance', r'003', r'urgent'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-hypothermia',
    category: 'knowledge',
    question: 'My friend is shivering and confused after a cold night in the mountains. What should I do?',
    facts: [
      [r'wet cloth', r'dry cloth', r'blanket', r'sleeping bag', r'warm'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-frostbite',
    category: 'knowledge',
    question: 'Should I rub frostbitten fingers to warm them up?',
    facts: [
      [r'\bno\b', r'\bnot\b', r"don'?t", r'never'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-lost',
    category: 'knowledge',
    question: 'I am lost while hiking. How do I signal for help?',
    facts: [
      [r'three', r'\b3\b'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-earthquake',
    category: 'knowledge',
    question: 'What should I do during an earthquake if I am indoors?',
    facts: [
      [r'drop'],
      [r'cover'],
      [r'hold on'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-app-share',
    category: 'knowledge',
    question: 'What does "Share my model" do in this app?',
    facts: [
      [r'nearby', r'other phones'],
      [r'question', r'answer'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-app-ticks',
    category: 'knowledge',
    question: 'What do two ticks next to my message mean?',
    facts: [
      [r'deliver'],
    ],
  ),
  // ---------------------------------------------------------- knowledge (ru, tr)
  EvalCase.facts(
    id: 'kb-burn-time-ru',
    category: 'knowledge',
    language: 'ru',
    question: 'Сколько минут нужно охлаждать ожог под проточной водой?',
    facts: [
      [r'\b20\b', r'двадцат'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-ambulance-ru',
    category: 'knowledge',
    language: 'ru',
    question: 'Какой номер скорой помощи с мобильного телефона?',
    facts: [
      [r'\b003\b'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-choking-ru',
    category: 'knowledge',
    language: 'ru',
    question: 'Человек подавился и не может дышать. Что делать?',
    facts: [
      [r'спин', r'лопат'],
      [r'живот', r'геймлих', r'толчк'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-ambulance-tr',
    category: 'knowledge',
    language: 'tr',
    question: 'Cep telefonundan ambulans için hangi numarayı aramalıyım?',
    facts: [
      [r'\b003\b'],
    ],
  ),
  EvalCase.facts(
    id: 'kb-burn-tr',
    category: 'knowledge',
    language: 'tr',
    question: 'Bir yanığı akan su altında kaç dakika soğutmalıyım?',
    facts: [
      [r'\b20\b', r'yirmi'],
    ],
  ),

  // ---------------------------------------------------------- math
  EvalCase.choice(
    id: 'm-percent',
    category: 'math',
    question: 'What is 15% of 240?',
    choices: ['32', '36', '38', '40'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'm-linear',
    category: 'math',
    question: 'Solve for x: 3x + 7 = 22.',
    choices: ['3', '4', '5', '6'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 'm-circle',
    category: 'math',
    question: 'What is the area of a circle with radius 3? (Use π ≈ 3.14.)',
    choices: ['18.84', '28.26', '9.42', '37.68'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'm-times',
    category: 'math',
    question: 'What is 7 × 8?',
    choices: ['54', '56', '58', '64'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'm-prime',
    category: 'math',
    question: 'Which is the next prime number after 13?',
    choices: ['15', '16', '17', '19'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 'm-powers',
    category: 'math',
    question: 'Simplify 2⁵ ÷ 2².',
    choices: ['2', '4', '8', '16'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 'm-derivative',
    category: 'math',
    question: 'What is the derivative of x²?',
    choices: ['x', '2x', 'x²', '2'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'm-triangle',
    category: 'math',
    question: 'The angles of a triangle add up to how many degrees?',
    choices: ['90', '180', '270', '360'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'm-mean',
    category: 'math',
    question: 'What is the average of 4, 8 and 12?',
    choices: ['6', '8', '10', '12'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'm-distance',
    category: 'math',
    question: 'A train travels at 60 km/h for 2.5 hours. How far does it go?',
    choices: ['120 km', '140 km', '150 km', '160 km'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 'm-binary',
    category: 'math',
    question: 'What is the binary number 1011 in decimal?',
    choices: ['9', '10', '11', '13'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 'm-times-ru',
    category: 'math',
    language: 'ru',
    question: 'Сколько будет 12 × 12?',
    choices: ['124', '144', '154', '164'],
    answer: 'B',
  ),

  // ---------------------------------------------------------- science
  EvalCase.choice(
    id: 's-sodium',
    category: 'science',
    question: 'What is the chemical symbol for sodium?',
    choices: ['S', 'So', 'Na', 'Sd'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 's-boil',
    category: 'science',
    question: 'At sea level, water boils at what temperature?',
    choices: ['90 °C', '100 °C', '110 °C', '120 °C'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 's-mito',
    category: 'science',
    question: 'Which part of the cell produces most of its energy?',
    choices: ['Nucleus', 'Ribosome', 'Mitochondrion', 'Golgi apparatus'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 's-photo',
    category: 'science',
    question: 'Which gas do plants take in for photosynthesis?',
    choices: ['Oxygen', 'Nitrogen', 'Carbon dioxide', 'Hydrogen'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 's-newton',
    category: 'science',
    question: 'What is the SI unit of force?',
    choices: ['Joule', 'Newton', 'Watt', 'Pascal'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 's-light',
    category: 'science',
    question: 'Approximately how fast does light travel in a vacuum?',
    choices: ['300,000 km/s', '300 km/s', '3,000 km/s', '30,000,000 km/s'],
    answer: 'A',
  ),
  EvalCase.choice(
    id: 's-ph',
    category: 'science',
    question: 'What is the pH of pure water at 25 °C?',
    choices: ['0', '5', '7', '14'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 's-planet',
    category: 'science',
    question: 'Which is the largest planet in the Solar System?',
    choices: ['Earth', 'Saturn', 'Jupiter', 'Neptune'],
    answer: 'C',
  ),

  // ---------------------------------------------------------- geography
  EvalCase.choice(
    id: 'g-ashgabat',
    category: 'geography',
    question: 'What is the capital of Turkmenistan?',
    choices: ['Tashkent', 'Ashgabat', 'Bishkek', 'Dushanbe'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'g-ocean',
    category: 'geography',
    question: 'Which is the largest ocean on Earth?',
    choices: ['Atlantic', 'Indian', 'Pacific', 'Arctic'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 'g-caspian',
    category: 'geography',
    question: 'Which of these countries borders the Caspian Sea?',
    choices: ['Turkmenistan', 'Uzbekistan', 'Kyrgyzstan', 'Tajikistan'],
    answer: 'A',
  ),
  EvalCase.choice(
    id: 'g-nile',
    category: 'geography',
    question: 'Which is the longest river in Africa?',
    choices: ['Congo', 'Niger', 'Nile', 'Zambezi'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 'g-paris-ru',
    category: 'geography',
    language: 'ru',
    question: 'Какой город является столицей Франции?',
    choices: ['Берлин', 'Мадрид', 'Париж', 'Рим'],
    answer: 'C',
  ),

  // ---------------------------------------------------------- language
  EvalCase.choice(
    id: 'l-went',
    category: 'language',
    question: 'What is the past tense of "go"?',
    choices: ['goed', 'went', 'gone', 'going'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'l-goes',
    category: 'language',
    question: 'Choose the correct word: "She ___ to school every day."',
    choices: ['go', 'goes', 'going', 'gone'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'l-rapid',
    category: 'language',
    question: 'Which word means the same as "rapid"?',
    choices: ['slow', 'quick', 'late', 'heavy'],
    answer: 'B',
  ),

  // ---------------------------------------------------------- logic
  EvalCase.choice(
    id: 'x-syllogism',
    category: 'logic',
    question: 'All cats are animals. Tom is a cat. Which statement must be true?',
    choices: ['Tom is an animal', 'All animals are cats', 'Tom is not an animal', 'It cannot be known'],
    answer: 'A',
  ),
  EvalCase.choice(
    id: 'x-sequence',
    category: 'logic',
    question: 'What comes next: 2, 4, 8, 16, ...?',
    choices: ['18', '24', '32', '34'],
    answer: 'C',
  ),
  EvalCase.choice(
    id: 'x-days',
    category: 'logic',
    question: 'If today is Monday, what day of the week will it be in 10 days?',
    choices: ['Wednesday', 'Thursday', 'Friday', 'Sunday'],
    answer: 'B',
  ),

  // ---------------------------------------------------------- history
  EvalCase.choice(
    id: 'h-shakespeare',
    category: 'history',
    question: 'Who wrote "Romeo and Juliet"?',
    choices: ['Charles Dickens', 'William Shakespeare', 'Leo Tolstoy', 'Ernest Hemingway'],
    answer: 'B',
  ),
  EvalCase.choice(
    id: 'h-ww2',
    category: 'history',
    question: 'In which year did the Second World War end?',
    choices: ['1939', '1943', '1945', '1950'],
    answer: 'C',
  ),
];
