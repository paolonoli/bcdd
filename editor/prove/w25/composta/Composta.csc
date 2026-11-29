ENTITY Composta VERSION 0.1
  PURPOSE "Una entità composta"
  OFFERS Servizio
  USES Fantasma
  COMPOSED OF
    a : Figlia
    b : Altra
    m : Mancante
  GUARANTEE c1: VERBAL "Compone le parti"
                VERIFY BY INSPECTION "il rapporto"
END
