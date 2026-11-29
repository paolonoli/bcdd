CSC Bozza VERSION 0.1
  STATUS HYPOTHESIS
  PURPOSE "Una bozza"
  EVENT IN premi
  STATE acceso : Boolean INITIAL false
  GUARANTEE g1: VERBAL "La luce si accende"
                VERIFY BY JUDGEMENT "l'operatore"
  GUARANTEE g2: WHENEVER premi THEN acceso = true WITHIN 1 s
END
