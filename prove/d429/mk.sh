#!/bin/bash
# genera prove/d429/casi/<nome>/LuceScale.csc: cambia solo la riga della parte pulsante
cd "$(dirname "$0")"
mk() { # nome, riga della parte (con eventuali righe di continuazione)
  mkdir -p casi/$1
  printf 'ENTITY LuceScale VERSION 0.3\n  PURPOSE "La luce delle scale"\n  OFFERS Pressione\n  OFFERS Luce\n  COMPOSED OF\n    %b\n    lampada : Lampada\nEND\n' "$2" > casi/$1/LuceScale.csc
}
mk q4 'pulsante : Pulsante [4]'
mk q44 'pulsante : Pulsante [4 .. 4]'
mk q1 'pulsante : Pulsante [1]'
mk q0 'pulsante : Pulsante [0]'
mk q15 'pulsante : Pulsante [1.5]'
mk aperto 'pulsante : Pulsante [4 ..]'
mk senzaprimo 'pulsante : Pulsante [.. 4]'
mk lettera 'pulsante : Pulsante [a]'
mk vuoto 'pulsante : Pulsante []'
mk spazio 'pulsante : Pulsante [ ]'
mk virgola 'pulsante : Pulsante [1, 4]'
mk negativo 'pulsante : Pulsante [-1 .. 4]'
mk stella 'pulsante : Pulsante [*]'
mk stella2 'pulsante : Pulsante [1 .. *]'
mk due 'pulsante : Pulsante [4] [5]'
mk doppia 'pulsante : Pulsante [[4]]'
mk chiusa2 'pulsante : Pulsante [4]]'
mk invertito 'pulsante : Pulsante [4 .. 2]'
mk invertito2 'pulsante : Pulsante [4..2]'
mk acapo 'pulsante : Pulsante [4 ..   -- copie\n    ]'
mk dopo 'pulsante : Pulsante [4] VERSION 0.1'
mk versione 'pulsante : Pulsante VERSION v1 [4]'
mk estraneo 'pulsante : Pulsante [4 \xe2\x80\xa6 4]'
mkdir -p casi/nonchiusa
printf 'ENTITY LuceScale VERSION 0.3\n  PURPOSE "La luce delle scale"\n  OFFERS Pressione\n  OFFERS Luce\n  COMPOSED OF\n    lampada : Lampada\n    pulsante : Pulsante [1 .. 4\nEND\n' > casi/nonchiusa/LuceScale.csc
mk facoltativa 'pulsante : Pulsante [0 .. 2]'
mk zeroaperto 'pulsante : Pulsante [0 ..]'
