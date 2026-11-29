ENTITY Vuota VERSION 0.1
  PURPOSE "Una entità solo di struttura"
  OFFERS Nuovo
  COMPOSED OF
    a : Sensore
    b : Sensore
  SCENARIO s1 EXPECT ADMITTED
    @0 s Nuovo.premi
END
