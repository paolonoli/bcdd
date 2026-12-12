# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 008:1:1 Catalogo dei testi per la persona composti in Nim dall'editor, in italiano e in inglese.
# 008:1:2 Come `src/bcddtesti.nim`: ogni voce ha la chiave, il testo italiano e il testo inglese; segnaposto posizionali `$1`..`$9`, `$$` è un
# 008:1:3 dollaro. Completezza a compilazione: la macro esige per ogni voce entrambi i testi. I testi che la pagina compone da dati stanno in
# 008:1:4 `pagina/testi.js`; qui restano solo quelli che nascono da azioni in Nim (rifiuti, esiti, riga d'uso, messaggi dell'avvio).
import std/macros

type Lingua* = enum
  lgEn = "en", lgIt = "it"

var lingua*: Lingua = lgEn   # 008:2:1 impostata all'avvio (e dal comando della barra), mai dalle azioni

macro catalogo(body: untyped): untyped =
  ## 008:3:1 Costruisce l'enumerato `Chiave` e la tabella `voci` dalle chiamate `voce(kNome, "it", "en")`.
  var enumFields = newNimNode(nnkEnumTy).add(newEmptyNode())
  var rows = newNimNode(nnkBracket)
  for st in body:
    if st.kind in {nnkCommentStmt, nnkEmpty}: continue
    st.expectKind nnkCommand
    if st.len != 4 or $st[0] != "voce":
      error("catalogo: attesa la forma voce(kNome, \"italiano\", \"inglese\")", st)
    enumFields.add st[1]
    rows.add newNimNode(nnkTupleConstr).add(
      newNimNode(nnkExprColonExpr).add(ident("it"), st[2]),
      newNimNode(nnkExprColonExpr).add(ident("en"), st[3]))
  let typeDef = newNimNode(nnkTypeSection).add(
    newNimNode(nnkTypeDef).add(newNimNode(nnkPostfix).add(ident("*"), ident("Chiave")), newEmptyNode(), enumFields))
  let tabName = newNimNode(nnkPostfix).add(ident("*"), ident("voci"))
  let tabType = newNimNode(nnkBracketExpr).add(ident("array"), ident("Chiave"),
    newNimNode(nnkTupleTy).add(newIdentDefs(ident("it"), ident("string")), newIdentDefs(ident("en"), ident("string"))))
  let tabDef = newNimNode(nnkConstSection).add(newNimNode(nnkConstDef).add(tabName, tabType, rows))
  result = newStmtList(typeDef, tabDef)

catalogo:

  voce kUsoEditor,
    "uso: bcdd-editor [--lang it|en] [--dir CARTELLA]... [NOME]",
    "usage: bcdd-editor [--lang it|en] [--dir FOLDER]... [NAME]"
  voce kScegliCartella,
    "Scegli una o più cartelle con i file CSC",
    "Choose one or more folders with the CSC files"
  voce kScegliAnnulla,
    "Annulla",
    "Cancel"
  voce kScegliApri,
    "Scegli",
    "Choose"
  voce kTitoloErrore,
    "bcdd-editor: avvio non riuscito",
    "bcdd-editor: cannot start"
  voce kLangNonValida,
    "bcdd-editor: --lang accetta it oppure en: $1",
    "bcdd-editor: --lang accepts it or en: $1"
  voce kVersioneNonLetta,
    "bcdd-editor conosce $1 versione $2; $3 risponde con forma $4, versione $5: non apro $6",
    "bcdd-editor knows $1 version $2; $3 answers with form $4, version $5: I am not opening $6"
  voce kVersioneSenzaLingua,
    "bcdd-editor conosce $1 versione $2; $3 non dice in che lingua parla (è un bcdd precedente): non apro $4",
    "bcdd-editor knows $1 version $2; $3 does not say which language it speaks (it is an earlier bcdd): I am not opening $4"
  voce kRigaMsg,
    "riga $1: $2",
    "line $1: $2"
  voce kRigaNonRiconosciuta,
    "riga $1: riga non riconosciuta: $2",
    "line $1: unrecognised line: $2"
  voce kPubNonAffidatoOfferto,
    "il connettore pubblico $1 (offerto) di $2 non è affidato a nessuna parte",
    "the public connector $1 (provided) of $2 is not assigned to any part"
  voce kPubNonAffidatoUsato,
    "il connettore pubblico $1 (usato) di $2 non è affidato a nessuna parte",
    "the public connector $1 (used) of $2 is not assigned to any part"
  voce kParteOffreNessuno,
    "la parte $1 offre il connettore $2, ma nessun'altra parte di $3 lo usa e $3 non lo mostra fra i suoi connettori pubblici",
    "the part $1 provides the connector $2, but no other part of $3 uses it and $3 does not show it among its public connectors"
  voce kParteUsaNessuno,
    "la parte $1 usa il connettore $2, ma nessun'altra parte di $3 lo offre e $3 non lo mostra fra i suoi connettori pubblici",
    "the part $1 uses the connector $2, but no other part of $3 provides it and $3 does not show it among its public connectors"
  voce kNonTrovoEntitaFile,
    "non trovo l'entità $1 nel suo file",
    "I cannot find the entity $1 in its file"
  voce kLatoNonValido,
    "lato non valido: $1",
    "invalid side: $1"
  voce kHaGiaParte,
    "$1 ha già una parte $2",
    "$1 already has a part $2"
  voce kMoltUnaSola,
    "compila tutti e due i numeri delle copie, oppure lasciali vuoti: per 4 copie scrivi da 4 a 4",
    "fill in both copy numbers, or leave both empty: for 4 copies write from 4 to 4"
  voce kMoltNonIntera,
    "i numeri delle copie devono essere interi, senza punto né segno",
    "the copy numbers must be whole numbers, with no decimal point and no sign"
  voce kMoltMassimoZero,
    "il massimo delle copie deve essere almeno 1",
    "the maximum number of copies must be at least 1"
  voce kMoltMassimoMinore,
    "il massimo delle copie non può essere minore del minimo",
    "the maximum number of copies cannot be less than the minimum"
  voce kMoltInvariata,
    "niente da cambiare: la parte $2 di $1 ha già il numero di copie scritto",
    "nothing to change: the part $2 of $1 already has this number of copies"
  voce kMoltNienteDaTogliere,
    "la parte $2 di $1 non ha copie da togliere",
    "the part $2 of $1 has no copies to remove"
  voce kParteGiaPrima,
    "la parte $2 di $1 è già la prima: prima di lei non c'è una parte da scambiare",
    "the part $2 of $1 is already the first: there is no part before it to swap with"
  voce kParteGiaUltima,
    "la parte $2 di $1 è già l'ultima: dopo di lei non c'è una parte da scambiare",
    "the part $2 of $1 is already the last: there is no part after it to swap with"
  voce kRigheApprovateOrdine,
    "$1 ha righe approvate: l'ordine delle parti non si può cambiare",
    "$1 has approved lines: the order of the parts cannot be changed"
  voce kNonHaParte,
    "$1 non ha una parte $2",
    "$1 does not have a part $2"
  voce kRigaNonTogliere,
    "la riga $1 di $2 è scritta in un modo che qui non so togliere: cambiala nella casella di testo",
    "the line $1 of $2 is written in a way that I cannot remove here: change it in the text box"
  voce kScriviFrase,
    "Scrivi una frase.",
    "Write a sentence."
  voce kTroppoLungaMax,
    "È troppo lunga: al massimo $1 caratteri.",
    "It is too long: at most $1 characters."
  voce kVVirgolette,
    "Non può contenere virgolette (\"): usa l'apostrofo.",
    "It cannot contain quotation marks (\"): use the apostrophe."
  voce kVUnaRiga,
    "Deve stare su una riga.",
    "It must fit on one line."
  voce kScriviNome,
    "Scrivi un nome.",
    "Write a name."
  voce kNomeNonValido,
    "Il nome «$1» non è valido: usa lettere, cifre e il trattino basso (_), comincia con una lettera, al massimo 64 caratteri.",
    "The name “$1” is not valid: use letters, digits and the underscore (_), start with a letter, at most 64 characters."
  voce kNomeNonValidoMin,
    "il nome «$1» non è valido: usa lettere, cifre e il trattino basso (_), comincia con una lettera, al massimo 64 caratteri",
    "the name “$1” is not valid: use letters, digits and the underscore (_), start with a letter, at most 64 characters"
  voce kNomeDispositivo,
    "il nome «$1» non si può usare: Windows lo riserva per sé (nomi riservati: CON, PRN, AUX, NUL, COM1-9, LPT1-9). Scegline un altro",
    "the name “$1” cannot be used: Windows reserves it (reserved names: CON, PRN, AUX, NUL, COM1-9, LPT1-9). Choose another name"
  voce kNomeNonValidoRiservataMin,
    "il nome «$1» non è valido: usa lettere, cifre e il trattino basso (_), comincia con una lettera, al massimo 64 caratteri, e non usare una parola del linguaggio",
    "the name “$1” is not valid: use letters, digits and the underscore (_), start with a letter, at most 64 characters, and do not use a word of the language"
  voce kParolaRiservata,
    "«$1» è una parola riservata del linguaggio.",
    "“$1” is a keyword of the language."
  voce kParolaRiservataMin,
    "«$1» è una parola riservata del linguaggio",
    "“$1” is a keyword of the language"
  voce kUnitaTempo,
    "«$1» è un'unità di tempo.",
    "“$1” is a unit of time."
  voce kNomeGiaEsiste,
    "Esiste già un nome uguale, di un evento o di uno stato.",
    "This name is already used by an event or a state."
  voce kVScegliSiNo,
    "Scegli sì o no.",
    "Choose yes or no."
  voce kVIntero,
    "Scrivi un numero intero, per esempio 3 oppure -3.",
    "Write a whole number, for example 3 or -3."
  voce kVReale,
    "Scrivi un numero, per esempio 0.5 oppure -20.0 (con il punto, non con la virgola).",
    "Write a number, for example 0.5 or -20.0 (with a point, not a comma)."
  voce kVNumero60,
    "Scrivi un numero, per esempio 60.",
    "Write a number, for example 60."
  voce kVScegliUnita,
    "Scegli secondi o millisecondi.",
    "Choose seconds or milliseconds."
  voce kVScegliTipo,
    "Scegli un tipo.",
    "Choose a type."
  voce kVScriviFormula,
    "Scrivi la formula.",
    "Write the formula."
  voce kVFormulaCarattere,
    "Ha un carattere che non si può scrivere nel file.",
    "It has a character that cannot be written in the file."
  voce kVOttoRighe,
    "Al massimo otto righe.",
    "At most eight lines."
  voce kVFormulaVuote,
    "Niente righe vuote dentro la formula.",
    "No empty lines inside the formula."
  voce kVScegliCome,
    "Scegli come si controlla.",
    "Choose how it is checked."
  voce kVScegliVerso,
    "Scegli se entra o esce.",
    "Choose input or output."
  voce kVGenereSconosciuto,
    "genere sconosciuto",
    "unknown kind"
  voce kNonTrovoNelFile,
    "non trovo $1 nel suo file",
    "I cannot find $1 in its file"
  voce kSoloInCsc,
    "presupposti, eventi e stati si scrivono solo nei connettori (file CSC), non nelle entità",
    "assumptions, events and states are written only in connectors (CSC files), not in entities"
  voce kScopoInCasella,
    "lo scopo di $1 si cambia nella casella di testo",
    "the purpose of $1 is changed in the text box"
  voce kMancaEnd,
    "non trovo la riga END che chiude $1: aggiungila in fondo, nella casella di testo",
    "I cannot find the END line that closes $1: add it at the bottom, in the text box"
  voce kRigaGiaApprovataCambia,
    "questa riga è già approvata (fa parte del contratto): per cambiarla usa Nuova versione",
    "this line is already approved (it is part of the contract): to change it use New version"
  voce kRigaCambiataNelFrattempo,
    "la riga $1 di $2 è cambiata nel frattempo: richiudi e riapri la scheda",
    "the line $1 of $2 has changed in the meantime: close and reopen the card"
  voce kScopoNonSiToglie,
    "lo scopo non si toglie: si cambia",
    "the purpose cannot be removed: it is changed"
  voce kRigaGiaApprovataTogli,
    "questa riga è già approvata (fa parte del contratto): per toglierla usa Nuova versione",
    "this line is already approved (it is part of the contract): to remove it use New version"
  voce kRigheNonCiSono,
    "le righe $1-$2 non ci sono più: chiudi la casella e riaprila",
    "the lines $1-$2 are no longer there: close the box and reopen it"
  voce kRigheCambiate,
    "le righe $1-$2 sono cambiate nel frattempo: chiudi la casella e riaprila",
    "the lines $1-$2 have changed in the meantime: close the box and reopen it"
  voce kTestoCarattere,
    "il testo ha un carattere che non si può scrivere nel file: toglilo e riprova",
    "the text has a character that cannot be written in the file: remove it and try again"
  voce kComScrivi,
    "scrivi che cosa cambia, in una frase",
    "write what changes, in one sentence"
  voce kComLunga,
    "è troppo lunga: al massimo 200 caratteri",
    "it is too long: at most 200 characters"
  voce kComUnaRiga,
    "deve stare su una riga",
    "it must fit on one line"
  voce kVersioneCifre,
    "il numero della versione si scrive con cifre e punti, per esempio 0.2",
    "the version number is written with digits and points, for example 0.2"
  voce kVersioneAdesso,
    "è il numero di adesso ($1): scrivine uno diverso",
    "it is the current number ($1): write a different one"
  voce kRigaNonApprovataDecisione,
    "la riga $1 di $2 non è approvata con una sua decisione, o non c'è più: guarda com'è adesso e riprova",
    "the line $1 of $2 is not approved with its own decision, or is no longer there: look at it as it is now and try again"
  voce kMancaIntestazione,
    "non trovo l'intestazione di $1: guarda il file e riprova",
    "I cannot find the header of $1: look at the file and try again"
  voce kMancaVersioneIntest,
    "non trovo la versione nell'intestazione di $1: guarda il file e riprova",
    "I cannot find the version in the header of $1: look at the file and try again"
  voce kMancaStatusIntest,
    "non trovo la riga STATUS dell'intestazione di $1: guarda il file e riprova",
    "I cannot find the STATUS line of the header of $1: look at the file and try again"
  voce kMancaStatusRiga,
    "non trovo lo STATUS nella riga $1 di $2: guarda il file e riprova",
    "I cannot find the STATUS in the line $1 of $2: look at the file and try again"
  voce kImpossibileLanciare,
    "impossibile lanciare $1",
    "cannot launch $1"
  voce kNonRiescoLeggere,
    "non riesco a leggere $1",
    "I cannot read $1"
  voce kScopoUnaFrase,
    "lo scopo dev'essere una frase su una riga, senza virgolette",
    "the purpose must be a sentence on one line, without quotation marks"
  voce kNomeGiaUsatoCartella,
    "il nome «$1» è già usato nella cartella",
    "the name “$1” is already used in the folder"
  voce kCscEsisteNonContiene,
    "$1.csc esiste già e non contiene la CSC $1",
    "$1.csc already exists and does not contain the CSC $1"
  voce kFileCambiatoLeggevo,
    "$1 è cambiato mentre lo leggevo: riprova",
    "$1 changed while I was reading it: try again"
  voce kNonTrovoEntitaCartella,
    "non trovo l'entità $1 nella cartella",
    "I cannot find the entity $1 in the folder"
  voce kNonTrovoCartella,
    "non trovo $1 nella cartella",
    "I cannot find $1 in the folder"
  voce kNienteTornare,
    "non c'è niente a cui tornare indietro",
    "there is nothing to undo"
  voce kFileTornatoAltro,
    "$1 è stato ricreato da un altro programma dopo l'ultima azione: non torno indietro",
    "$1 was recreated by another program after the last action: I am not undoing it"
  voce kFileNonSiLegge,
    "$1 non si legge più: non torno indietro",
    "$1 can no longer be read: I am not undoing it"
  voce kFileModificatoAltro,
    "$1 è stato modificato da un altro programma dopo l'ultima azione: non torno indietro",
    "$1 was modified by another program after the last action: I am not undoing it"
  voce kUltimaSoloCreato,
    "l'ultima azione ha solo creato $1, e un file .csc non si cancella: cancellalo tu",
    "the last action only created $1, and a .csc file is not deleted: delete it yourself"
  voce kRestaUnFile,
    "il file $1 resta: un file .csc non si cancella",
    "the file $1 stays: a .csc file is not deleted"
  voce kRestanoFile,
    "restano i file $1: un file .csc non si cancella",
    "the files $1 stay: a .csc file is not deleted"
  voce kRimessiScritti,
    " Ho rimesso com'erano i file già scritti.",
    " I restored the files already written."
  voce kNonRimessiScritti,
    " Non sono riuscito a rimettere com'erano i file già scritti: $1",
    " I could not restore the files already written: $1"
  voce kPostoNonVa,
    "il nome della parte $1 non va bene",
    "the part name $1 is not valid"
  voce kNonDentroSeStessa,
    "$1 non si mette dentro se stessa",
    "$1 cannot be put inside itself"
  voce kGiaDentroGiro,
    "$1 sta già dentro $2: mettere $2 dentro $1 farebbe un ciclo",
    "$1 is already inside $2: putting $2 inside $1 would make the composition circular"
  voce kHaGiaPosto,
    "$1 ha già una parte che si chiama $2",
    "$1 already has a part called $2"
  voce kRigheScritte,
    "righe: $1",
    "lines: $1"
  voce kDialogoScritto,
    "dialogo: $1",
    "dialogue: $1"
  voce kNienteDaScrivere,
    "niente da scrivere",
    "nothing to write"
  voce kRestanoDaApprovareProfilo,
    "restano da approvare finché il profilo $1 non è approvato",
    "they stay pending approval until the profile $1 is approved"
  voce kFileCambiatoLetto,
    "$1 è cambiato dopo che l'hai letto: guarda com'è adesso e riprova",
    "$1 changed after you read it: look at it as it is now and try again"
  voce kPrimaErrori,
    "Prima correggi gli errori: un file con errori non si approva",
    "Correct the errors first: a file with errors cannot be approved"
  voce kIntestGiaApprovata,
    "l'intestazione di $1 è già approvata",
    "the header of $1 is already approved"
  voce kRigaNonCEPiu,
    "la riga $1 di $2 non c'è più o è già approvata: guarda com'è adesso e riprova",
    "the line $1 of $2 is no longer there or is already approved: look at it as it is now and try again"
  voce kUnaRigaApprovata,
    "1 riga approvata",
    "1 line approved"
  voce kNRigheApprovate,
    "$1 righe approvate",
    "$1 lines approved"
  voce kUnaRigaResta,
    "; 1 riga resta da approvare",
    "; 1 line stays pending approval"
  voce kNRigheRestano,
    "; $1 righe restano da approvare",
    "; $1 lines stay pending approval"
  voce kApprovateNonApprovata,
    "Approvate: $1. Non approvata: $2 ($3). Con «Torna indietro di un'azione» tornano tutte come prima.",
    "Approved: $1. Not approved: $2 ($3). “Undo the last action” puts them all back as before."
  voce kDecisioneFraParentesi,
    " ($1)",
    " ($1)"
  voce kNonTrovoFileCartella,
    "non trovo il file $1 nella cartella",
    "I cannot find the file $1 in the folder"
  voce kFormeApprovate,
    "forme concrete approvate ($1)",
    "concrete forms approved ($1)"
  voce kProfiloApprovatoEst,
    "profilo approvato, con le sue estensioni ($1)",
    "profile approved, with its extensions ($1)"
  voce kNonTrovoConnettoreCartella,
    "non trovo il connettore $1 nella cartella",
    "I cannot find the connector $1 in the folder"
  voce kNonTrovoVersione,
    "non trovo la versione di $1",
    "I cannot find the version of $1"
  voce kFormeGiaNome,
    "queste forme concrete hanno già il nome «$1»: scegline un altro",
    "these concrete forms already have the name “$1”: choose another one"
  voce kProfiloEsiste,
    "c'è già un profilo $1 nella cartella",
    "there is already a profile $1 in the folder"
  voce kFileEsiste,
    "il file $1.csc esiste già",
    "the file $1.csc already exists"
  voce kProfiloImportato,
    "il profilo $1 è importato da $2 $3: non si toglie",
    "the profile $1 is imported by $2 $3: it cannot be removed"
  voce kNonTrovoProfilo,
    "non trovo il profilo $1",
    "I cannot find the profile $1"
  voce kFileHaAltroProfilo,
    "$1 contiene anche altro, oltre al profilo: non lo tolgo",
    "$1 contains something else besides the profile: I am not removing it"
  voce kProfiloApprovatoNo,
    "il profilo $1 è approvato: non si toglie",
    "the profile $1 is approved: it cannot be removed"
  voce kProfiloApprovatoBreve,
    "il profilo è approvato",
    "the profile is approved"
  voce kNonParteDiSe,
    "$1 non può essere parte di se stessa",
    "$1 cannot be a part of itself"
  voce kNonCEEntitaCartella,
    "non c'è un'entità $1 nella cartella",
    "there is no entity $1 in the folder"
  voce kNonTrovoParteIn,
    "non trovo la parte $1 in $2",
    "I cannot find the part $1 in $2"
  voce kDuePartiDi,
    "le due parti devono essere parti di $1",
    "the two parts must be parts of $1"
  voce kOffreUsaDiverse,
    "chi offre e chi usa devono essere due parti diverse",
    "whoever provides and whoever uses must be two different parts"
  voce kScegliDueEntita,
    "scegli due entità diverse",
    "choose two different entities"
  voce kOffreUnaDelleDue,
    "chi offre deve essere una delle due entità",
    "whoever provides must be one of the two entities"
  voce kGiaCollegate,
    "$1 e $2 sono già collegate su $3: non scrivo niente",
    "$1 and $2 are already connected on $3: nothing is written"
  voce kOffreGia,
    "$1 offre già $2: due entità che offrono non si collegano, una delle due deve usarlo",
    "$1 already provides $2: two entities that provide it cannot be connected, one of them must use it"
  voce kUsaGia,
    "$1 usa già $2: due entità che usano non si collegano, una delle due deve offrirlo",
    "$1 already uses $2: two entities that use it cannot be connected, one of them must provide it"
  voce kNonTrovoPostoIn,
    "non trovo la parte $1 in $2",
    "I cannot find the part $1 in $2"
  voce kPostoGiaIn,
    "$1 sta già in $2",
    "$1 is already in $2"
  voce kRigheApprovatePosto,
    "$1 ha righe approvate: la parte $2 non si toglie",
    "$1 has approved lines: the part $2 cannot be removed"
  voce kPostoInVariante,
    "$1 usa $3 nella parte $2, dentro una variante: da qui non tolgo $3, perché il programma potrebbe cambiare la riga di un'altra scelta. Modificare il file a mano",
    "$1 uses $3 in the part $2, inside a variant: I am not removing $3 from here, because the program could change the line of another choice. Edit the file by hand"
  voce kGruppoGiaUsato,
    "$1 ha già un gruppo di scelte $2: usare «Scelta nuova in un gruppo esistente».",
    "$1 already has a choice group $2: use “New choice in an existing group”."
  voce kGruppoNonCe,
    "$1 non ha un gruppo di scelte $2: usare «Gruppo nuovo».",
    "$1 has no choice group $2: use “New group”."
  voce kSceltaGiaUsata,
    "Il gruppo $1 ha già la scelta $2: scegliere un altro nome.",
    "Group $1 already has the choice $2: choose another name."
  voce kScelteUguali,
    "Le due scelte devono avere nomi diversi.",
    "The two choices must have different names."
  voce kNomeParteCompatibile,
    "Il nome $1 è già usato alla riga $2 da una parte che può stare insieme alla scelta nuova: scegliere un altro nome.",
    "The name $1 is already used on line $2 by a part that can coexist with the new choice: choose another name."
  voce kVarianteScrittaMale,
    "$1 ha una riga VARIANT scritta male, alla riga $2: correggerla nel file prima di aggiungere una variante.",
    "$1 has a malformed VARIANT line, at line $2: fix it in the file before adding a variant."
  voce kUltimaDelSegmento,
    "$1 è l'unica riga della scelta $2 = $3: togliendola la scelta resterebbe vuota. Perché la parte possa mancare in una scelta, dare alla parte le copie [0 .. 1].",
    "$1 is the only line of choice $2 = $3: removing it would leave the choice empty. So that the part can be missing from a choice, give the part the copy range [0 .. 1]."
  voce kDVariante,
    "aggiunta una variante al gruppo $1 di $2",
    "added a variant to the group $1 of $2"
  voce kFileContieneAltro,
    "$1 contiene anche altro: non lo tolgo",
    "$1 contains something else too: I am not removing it"
  voce kRigheApprovateNonSiToglie,
    "$1 ha righe approvate: non si toglie",
    "$1 has approved lines: it cannot be removed"
  voce kRigheApprovatePostoQuindi,
    "$1 ha righe approvate: la parte $2 non si toglie, quindi non tolgo $3",
    "$1 has approved lines: the part $2 cannot be removed, so I am not removing $3"
  voce kPostiToltiConnettoriRestano,
    "le parti sono tolte, i connettori restano",
    "the parts are removed, the connectors stay"
  voce kConnettoriRestano,
    "i connettori restano",
    "the connectors stay"
  voce kScopoUnaFrase200,
    "lo scopo dev'essere una frase su una riga, senza virgolette, al più 200 caratteri",
    "the purpose must be a sentence on one line, without quotation marks, at most 200 characters"
  voce kCreatoScopoNo,
    "il file $1.csc è stato creato, ma lo scopo non si è scritto: $2",
    "the file $1.csc was created, but the purpose was not written: $2"
  voce kCscUsatoDa,
    "$1 è usato da $2: prima si scollega",
    "$1 is used by $2: disconnect it first"
  voce kNessunaEntitaLoUsava,
    "nessuna entità lo usava",
    "no entity used it"
  voce kGiroChiuso,
    "il giro è chiuso, non è stato scritto niente",
    "the round is closed, nothing was written"
  voce kAzioneSconosciuta,
    "azione sconosciuta",
    "unknown action"
  voce kDNuovaEntita,
    "nuova entità $1",
    "new entity $1"
  voce kDPubblico,
    "connettore $1$2 di $3",
    "connector $1$2 of $3"
  voce kDParte,
    "parte $1 di $2",
    "part $1 of $2"
  voce kDMolteplicita,
    "copie della parte $1 di $2",
    "copies of the part $1 of $2"
  voce kDOrdineParti,
    "ordine delle parti di $1",
    "order of the parts of $1"
  voce kDPassa,
    "$1$2 affidato a $3",
    "$1$2 assigned to $3"
  voce kDConnettore,
    "connettore $1 in $2",
    "connector $1 in $2"
  voce kDCollega,
    "collegate $1 e $2 su $3",
    "connected $1 and $2 on $3"
  voce kDScollegaPassaggio,
    "scollegato $1 da $2",
    "disconnected $1 from $2"
  voce kDScollegaAccoppiamento,
    "scollegato $1 fra $2 e $3",
    "disconnected $1 between $2 and $3"
  voce kDTogliParte,
    "tolta la parte $1 da $2",
    "removed the part $1 from $2"
  voce kDPortaFuori,
    "portata fuori la parte $1 da $2",
    "moved the part $1 out of $2 to the top level of the tree"
  voce kDMettiDentro,
    "messa $1 dentro $2, come parte $3",
    "put $1 inside $2, as the part $3"
  voce kDSposta,
    "spostata la parte $1 da $2 a $3",
    "moved the part $1 from $2 to $3"
  voce kDTogliEntita,
    "tolta l'entità $1",
    "removed the entity $1"
  voce kDTogliPubblico,
    "tolto il connettore $1$2 da $3",
    "removed the connector $1$2 from $3"
  voce kDCscNuova,
    "connettore $1 creato",
    "connector $1 created"
  voce kDTogliCsc,
    "tolto il connettore $1",
    "removed the connector $1"
  voce kDCompletaScrivi,
    "Completa di $1: righe e dialogo scritti",
    "Complete $1: lines and dialogue written"
  voce kDApprovaRighe,
    "approvate $1 di $2",
    "approved $1 of $2"
  voce kDApprovaIntero,
    "approvato il connettore $1",
    "approved the connector $1"
  voce kDCasellaRigaTolta,
    "riga $1 di $2: tolta",
    "line $1 of $2: removed"
  voce kDCasellaRigheTolte,
    "righe $1-$2 di $3: tolte",
    "lines $1-$2 of $3: removed"
  voce kDCasellaRigaCambiata,
    "riga $1 di $2: cambiata",
    "line $1 of $2: changed"
  voce kDCasellaRigheCambiate,
    "righe $1-$2 di $3: cambiate",
    "lines $1-$2 of $3: changed"
  voce kDNuovaVersione,
    "versione $1 di $2 preparata",
    "version $1 of $2 prepared"
  voce kDSemplifica,
    "Semplifica: versione $1 di $2",
    "Simplify: version $1 of $2"
  voce kSemScritta,
    "versione $1 scritta; righe da approvare: $2",
    "version $1 written; lines pending approval: $2"
  voce kSemCambiato,
    "Il file è cambiato dopo le proposte: non ho scritto niente. Rifai la verifica, poi premi di nuovo «Semplifica»",
    "The file has changed since the proposals: I wrote nothing. Run the check again, then press “Simplify” again"
  voce kDNuovaVersioneN,
    "Nuova versione di $1 file",
    "New version of $1 files"
  voce kRipetiAzione,
    "Ora si può ripetere: $1.",
    "$1 can now be repeated."
  voce kBloccantiAMano,
    "Queste righe non si rimettono da approvare con Nuova versione: $1. Vanno rimesse a mano nel file.",
    "These lines cannot be returned to pending approval with New version: $1. They must be changed by hand in the file."
  voce kTogliBloccataDa,
    "$1 non si toglie: righe approvate in $2.",
    "$1 cannot be removed: approved lines in $2."
  voce kRipTogliEntita,
    "togliere l'entità $1",
    "Removing the entity $1"
  voce kRipTogliCsc,
    "togliere il connettore $1",
    "Removing the connector $1"
  voce kRipSposta,
    "spostare la parte $1 di $2",
    "Moving the part $1 of $2"
  voce kRipPortaFuori,
    "portare fuori la parte $1 da $2",
    "Moving the part $1 out of $2"
  voce kRipOrdine,
    "cambiare l'ordine delle parti di $1",
    "Changing the order of the parts of $1"
  voce kRipRinomina,
    "rinominare $1 in $2",
    "Renaming $1 to $2"
  voce kDBloccoRigaTolta,
    "riga $1 di $2: tolta",
    "line $1 of $2: removed"
  voce kDBloccoRigheTolte,
    "righe $1-$2 di $3: tolte",
    "lines $1-$2 of $3: removed"
  voce kDBloccoRigaCambiata,
    "riga $1 di $2: cambiata",
    "line $1 of $2: changed"
  voce kDBloccoRigheCambiate,
    "righe $1-$2 di $3: cambiate",
    "lines $1-$2 of $3: changed"
  voce kDBloccoCreaForme,
    "forme concrete di $1 create",
    "concrete forms of $1 created"
  voce kDBloccoCreaPiano,
    "piano di prova di $1 creato",
    "verification plan of $1 created"
  voce kDProfiloCrea,
    "profilo $1 creato",
    "profile $1 created"
  voce kDProfiloTogli,
    "tolto il profilo $1",
    "removed the profile $1"
  voce kDApprovaBloccoForme,
    "approvate le forme concrete «$1»",
    "approved the concrete forms “$1”"
  voce kDApprovaBloccoProfilo,
    "approvato il profilo $1",
    "approved the profile $1"
  voce kDSchedaScopo,
    "scopo di $1 cambiato",
    "purpose of $1 changed"
  voce kDSchedaPromessaAggiungi,
    "promessa$1 di $2: aggiunta",
    "guarantee$1 of $2: added"
  voce kDSchedaPromessaCambia,
    "promessa$1 di $2: cambiata",
    "guarantee$1 of $2: changed"
  voce kDSchedaPromessaTogli,
    "promessa$1 di $2: tolta",
    "guarantee$1 of $2: removed"
  voce kDSchedaIpotesiAggiungi,
    "presupposto$1 di $2: aggiunto",
    "assumption$1 of $2: added"
  voce kDSchedaIpotesiCambia,
    "presupposto$1 di $2: cambiato",
    "assumption$1 of $2: changed"
  voce kDSchedaIpotesiTogli,
    "presupposto$1 di $2: tolto",
    "assumption$1 of $2: removed"
  voce kDSchedaEventoAggiungi,
    "evento$1 di $2: aggiunto",
    "event$1 of $2: added"
  voce kDSchedaEventoCambia,
    "evento$1 di $2: cambiato",
    "event$1 of $2: changed"
  voce kDSchedaEventoTogli,
    "evento$1 di $2: tolto",
    "event$1 of $2: removed"
  voce kDSchedaStatoAggiungi,
    "stato$1 di $2: aggiunto",
    "state$1 of $2: added"
  voce kDSchedaStatoCambia,
    "stato$1 di $2: cambiato",
    "state$1 of $2: changed"
  voce kDSchedaStatoTogli,
    "stato$1 di $2: tolto",
    "state$1 of $2: removed"
  voce kDAzione,
    "$1",
    "$1"
  voce kEsitoScrittiIFile,
    "Scritti i file: $1",
    "Files written: $1"
  voce kEsitoFatto,
    "Fatto.",
    "Done."
  voce kEsitoToltoIlFile,
    "tolto il file $1",
    "removed the file $1"
  voce kEsitoToltiIFile,
    "tolti i file $1",
    "removed the files $1"
  voce kEsciNonTrovoBcdd,
    "bcdd-editor: non trovo bcdd in $1",
    "bcdd-editor: I cannot find bcdd in $1"
  voce kEsciCartellaNonTrovata,
    "bcdd-editor: cartella non trovata: $1",
    "bcdd-editor: folder not found: $1"
  voce kEsciCartellaNonLeggibile,
    "bcdd-editor: cartella non leggibile: $1",
    "bcdd-editor: folder not readable: $1"
  voce kEsciNessunaEntita,
    "bcdd-editor: nessuna entità $1 in $2",
    "bcdd-editor: no entity $1 in $2"
  voce kCartellaSenzaPercorso,
    "La cartella «$1» non si può usare perché questo computer non la raggiunge come una cartella sua. Di solito è una cartella di rete non collegata: collegala come unità o come cartella di rete, poi scegli di nuovo la cartella.",
    "The folder “$1” cannot be used because this computer cannot reach it as one of its own folders. It is usually a network folder that is not connected: connect it as a drive or as a network folder, then choose the folder again."
  voce kCartellaGiaNellElenco,
    "La cartella «$1» è già nell'elenco.",
    "The folder \"$1\" is already in the list."
  voce kCartellaNonSiTrova,
    "La cartella «$1» non si trova: controlla che esista e sia collegata.",
    "The folder “$1” cannot be found: check that it exists and is connected."
  voce kCartelleAggiunte,
    "aggiunte le cartelle: $1",
    "folders added: $1"
  voce kCartellaAggiunta,
    "aggiunta la cartella $1",
    "folder added: $1"
  voce kSottoNessuna,
    "nessuna sottocartella nuova con file .csc",
    "no new subfolders containing .csc files"
  voce kSottoUna,
    "aggiunta una sottocartella con file .csc",
    "added 1 subfolder containing .csc files"
  voce kSottoAggiunte,
    "aggiunte $1 sottocartelle con file .csc",
    "added $1 subfolders containing .csc files"
  voce kSottoAvvio,
    "Prima apertura di questa cartella: $1. Se non ti servono, toglile con «Cartelle».",
    "First opening of this folder: $1. If you do not need them, remove them with “Folders”."
  voce kCartellaTolta,
    "tolta la cartella $1 (i suoi file restano dove sono)",
    "folder removed: $1 (its files stay where they are)"
  voce kCartellaUltima,
    "Deve restare almeno una cartella.",
    "At least one folder must remain."
  voce kEsciDisplay,
    "bcdd-editor: non riesco ad aprire il display",
    "bcdd-editor: I cannot open the display"
  voce kLinguaRicordataNo,
    "la lingua non è stata ricordata: la scelta vale per questa finestra",
    "the language could not be saved: the choice applies to this window only"
  voce kLinguaCambiata,
    "lingua: $1",
    "language: $1"
  voce kRicaricato,
    "ricaricato dal disco",
    "reloaded from disk"
  # 008:5:1 La rinomina: l'esito dopo la scrittura e il giornale di una rinomina interrotta
  voce kRinomEsito,
    "Rinominato $1 in $2: $3 in $4$5$6.$7",
    "Renamed $1 to $2: $3 in $4$5$6.$7"
  voce kRinomRighe,
    "$1 righe",
    "$1 lines"
  voce kRinomRiga1,
    "1 riga",
    "1 line"
  voce kRinomFile,
    "$1 file",
    "$1 files"
  voce kRinomFile1,
    "1 file",
    "1 file"
  voce kRinomFileRin,
    ", $1 file rinominati",
    ", $1 files renamed"
  voce kRinomFileRin1,
    ", 1 file rinominato",
    ", 1 file renamed"
  voce kRinomTestiResta,
    "; $1 testi restano con il nome vecchio",
    "; $1 texts keep the old name"
  voce kRinomTestiResta1,
    "; 1 testo resta con il nome vecchio",
    "; 1 text keeps the old name"
  voce kRinomTornare,
    " Per tornare indietro rinomina $1 in $2.",
    " To undo, rename $1 back to $2."
  voce kRinomRisposta,
    "bcdd non ha risposto come previsto: $1",
    "bcdd did not answer as expected: $1"
  # 008:5:2 Le parti con il nome dell'entità: il messaggio di stato e il riquadro di una fila interrotta
  voce kRinomParti,
    "Parti rinominate: $1.",
    "Parts renamed: $1."
  voce kRinomFilaInterrotta,
    "Rinominata l'entità $1 in $2; parti rinominate: $3 di $4. La parte $5 di $6 non è stata rinominata: $7. Le altre parti si rinominano dal Banco con «Rinomina la parte…».",
    "Entity $1 renamed to $2; parts renamed: $3 of $4. The part $5 of $6 was not renamed: $7. The other parts can be renamed from the Workbench with “Rename the part…”."
  voce kRinomAnteprimaCambiata,
    "l'anteprima è cambiata",
    "the preview has changed"
  voce kGiornalePresente,
    "c'è una rinomina interrotta in $1: non scrivo finché non la ripristini",
    "there is an interrupted rename in $1: I am not writing until you recover it"
  voce kRipristinoFatto,
    "rinomina ripristinata",
    "rename recovered"
  voce kLatoOfferto,
    " (offerto)",
    " (provided)"
  voce kLatoUsato,
    " (usato)",
    " (used)"
  voce kHaGiaOffre,
    "$1 offre già $2",
    "$1 already provides $2"
  voce kHaGiaUsa,
    "$1 usa già $2",
    "$1 already uses $2"
  voce kNonHaOffre,
    "$1 non offre $2",
    "$1 does not provide $2"
  voce kNonHaUsa,
    "$1 non usa $2",
    "$1 does not use $2"

  # .. : «Nuova decisione», il registro e il file di rinvio
  voce kRegIdNonValido,
    "l'ID non è valido: scrivi D- e da 1 a 6 cifre (per esempio D-12)",
    "the ID is not valid: write D- and 1 to 6 digits (for example D-12)"
  voce kRegIdUsato,
    "$1 è già usato (nel registro, o come «RATIFIED BY» in un file delle cartelle aperte): il primo numero libero ora è $2",
    "$1 is already used (in the register, or as “RATIFIED BY” in a file in the open folders): the first free number is now $2"
  voce kRegDataNonValida,
    "la data non è valida: scrivila come AAAA-MM-GG",
    "the date is not valid: write it as YYYY-MM-DD"
  voce kRegCampoVuoto,
    "il campo «$1» è obbligatorio",
    "the field “$1” is required"
  voce kRegCampoLungo,
    "il campo «$1» è troppo lungo: al massimo $2 caratteri",
    "the field “$1” is too long: at most $2 characters"
  voce kRegCarattereControllo,
    "il campo «$1» contiene un carattere non scrivibile nel registro: toglilo",
    "the field “$1” contains a character that cannot be written in the register: remove it"
  voce kRegStatoNonValido,
    "lo stato non è valido: scegli Chiuso, Aperto o In corso",
    "the status is not valid: choose Closed, Open or In progress"
  voce kRegCampoChi,
    "Chi decide",
    "Who decides"
  voce kRegCampoCosa,
    "Cosa approva",
    "What it approves"
  voce kRegCampoPerche,
    "Perché",
    "Why"
  voce kRegDirNonEsiste,
    "la cartella del registro non esiste: $1",
    "the register folder does not exist: $1"
  voce kRegU4,
    "c'è già un WORK_REGISTER.md senza decisioni in $1: aggiungi a mano la prima decisione, scrivi un rinvio al registro, o indica il registro con [Registro delle decisioni]",
    "there is already a WORK_REGISTER.md without decisions in $1: add the first decision by hand, write a pointer to the register, or name the register with [Decision register]"
  voce kRegG1Vuoto,
    "il registro $1 non ha decisioni: aggiungi a mano la prima",
    "the register $1 has no decisions: add the first one by hand"
  voce kRegNonValido,
    "il registro delle decisioni non è valido ($1): correggilo a mano",
    "the decision register is not valid ($1): correct it by hand"
  voce kRegCambiato,
    "il registro è cambiato mentre lo scrivevo: riprova",
    "the register changed while I was writing it: try again"
  voce kRegNonScrivo,
    "non riesco a scrivere il registro $1: $2",
    "I cannot write the register $1: $2"
  voce kRegCopiaNo,
    "non riesco a fare la copia di sicurezza $1: non scrivo il registro",
    "I cannot make the backup copy $1: I am not writing the register"
  voce kRegNonLeggo,
    "non riesco a leggere il registro $1: supera i 4 MB o non è in UTF-8",
    "I cannot read the register $1: exceeds 4 MB or is not UTF-8"
  voce kRegRegistrataNonApprovata,
    "Registrata $1 nel registro $2; l'approvazione non è riuscita: $3. Per riprovare scegli $1 dal menu",
    "Recorded $1 in the register $2; the approval failed: $3. To try again choose $1 from the menu"
  voce kRegTornaIndietro,
    "la decisione $1 resta nel registro",
    "the decision $1 stays in the register"
  # : i testi delle domande tenute per dopo composti in Nim (esito, Torna indietro, tempo 3 senza il file delle domande)
  voce kDomEsito,
    "1 domanda tenuta per dopo",
    "1 question kept for later"
  voce kDomEsitoN,
    "$1 domande tenute per dopo",
    "$1 questions kept for later"
  voce kDomTornaIndietro,
    "le domande a cui hai risposto non sono rimesse fra quelle tenute per dopo",
    "the questions you answered are not put back among those kept for later"
  voce kRegNotaRegistrata,
    "decisione $1 registrata in $2",
    "decision $1 recorded in $2"
  voce kRegRinvioScritto,
    "Ho scritto il rinvio a $1; la decisione non è stata registrata: $2",
    "I wrote the pointer to $1; the decision was not recorded: $2"
  voce kRegAltreCartelle,
    "le cartelle aperte fuori da $1 non trovano questo registro: per usarlo anche lì scegli «Il registro è in un'altra cartella…» alla prossima Nuova decisione, o indica il registro con [Registro delle decisioni]",
    "open folders outside $1 do not find this register: to use it there too, choose “The register is in another folder…” at the next New decision, or name the register with [Decision register]"
  voce kRegNotaRinvio,
    "rinvio a $1 scritto in $2",
    "pointer to $1 written in $2"
  voce kRegRinvioNonOfferto,
    "per questo file non si può indicare un registro in un'altra cartella: il registro c'è già, o c'è un rinvio sbagliato da correggere a mano",
    "for this file a register in another folder cannot be named: the register is already there, or there is a wrong pointer to correct by hand"
  voce kRegRinvioNonScelto,
    "scegli il file del registro: «Il registro è in un'altra cartella…»",
    "choose the register file: “The register is in another folder…”"
  voce kRegRinvioNonRisulta,
    "dopo il rinvio il registro risulta un altro file ($1): non scrivo la decisione",
    "after the pointer the register is another file ($1): I am not writing the decision"
  voce kRinvioNonMd,
    "il file scelto non è un file .md",
    "the chosen file is not a .md file"
  voce kRinvioAssente,
    "il file scelto non c'è",
    "the chosen file does not exist"
  voce kRinvioGrande,
    "il file scelto supera i 4 MB",
    "the chosen file is over 4 MB"
  voce kRinvioUtf8,
    "il file scelto non è in UTF-8",
    "the chosen file is not UTF-8"
  voce kRinvioNoDecisioni,
    "il file scelto non ha decisioni",
    "the chosen file has no decisions"
  voce kRinvioARinvio,
    "il file scelto è a sua volta un rinvio",
    "the chosen file is itself a pointer"
  voce kRinvioStesso,
    "il file scelto è il WORK_REGISTER.md di questa cartella",
    "the chosen file is the WORK_REGISTER.md of this folder"
  voce kRinvioPercorso,
    "il percorso del file scelto non si può scrivere in un rinvio",
    "the path of the chosen file cannot be written in a pointer"
  voce kRinvioScegliTitolo,
    "Scegli il file del registro delle decisioni",
    "Choose the file of the decision register"
  voce kRinvioFiltro,
    "File Markdown (*.md)",
    "Markdown files (*.md)"
  voce kRinvioIntestazione,
    "# WORK_REGISTER — rinvio",
    "# WORK_REGISTER — pointer"
  voce kRinvioFrase,
    "Il registro delle decisioni di questa cartella è $1 (BcddTool/DESIGN_RIFERIMENTI.md §6.7).",
    "The decision register of this folder is $1 (BcddTool/DESIGN_RIFERIMENTI.md §6.7)."
  voce kRinvioEtichetta,
    "[Registro delle decisioni]: $1",
    "[Decision register]: $1"
  voce kDRegistraApprova,
    "una decisione registrata e approvata ($1)",
    "a decision recorded and approved ($1)"

  # : il tempo massimo dei comandi `bcdd` (TM3-TM9); $1 = «bcdd check Luce.csc», $2 = i secondi del limite
  voce kAttesaTitolo,
    "bcdd non risponde",
    "bcdd is not responding"
  voce kAttesaTesto,
    "Il comando «$1» non ha risposto entro $2 secondi.<br>Riprova: aspetto altri $2 secondi.<br>Interrompi: fermo il comando e chiudo l'editor.",
    "The command “$1” did not respond within $2 seconds.<br>Retry: I wait another $2 seconds.<br>Stop: I stop the command and close the editor."
  voce kAttesaTestoAzione,
    "Il comando «$1» non ha risposto entro $2 secondi.<br>Riprova: aspetto altri $2 secondi.<br>Interrompi: fermo il comando, l'azione non viene completata e rileggo le cartelle.",
    "The command “$1” did not respond within $2 seconds.<br>Retry: I wait another $2 seconds.<br>Stop: I stop the command, the action is not completed and I reload the folders."
  voce kAttesaRiprova,
    "Riprova",
    "Retry"
  voce kAttesaInterrompi,
    "Interrompi",
    "Stop"
  voce kComandoInterrotto,
    "Ho interrotto «$1», che non rispondeva: l'azione non è completata.",
    "I stopped “$1”, which was not responding: the action is not completed."
  voce kAvvioInterrotto,
    "bcdd-editor: avvio interrotto: «$1» non ha risposto entro $2 secondi",
    "bcdd-editor: start-up stopped: “$1” did not respond within $2 seconds"
  # un file che `bcdd` non ha controllato non si scrive
  voce kFileSaltato,
    "$1 non è stato controllato da bcdd: correggilo e premi Ricarica.",
    "$1 was not checked by bcdd: fix it and press Reload."
  # : al clic su Approva il numero non è più nel registro
  voce kRegistroDelleDecisioni,
    "delle decisioni",
    "of decisions"
  voce kApNonPiuNelRegistro,
    "$1 non è più nel registro $2: non approvo. Premi Ricarica.",
    "$1 is no longer in the register $2: I am not approving. Press Reload."

  # : «Copia per una nuova progettazione»
  voce kCopiaEsiste,
    "$1 esiste già: scegliere un altro nome.",
    "$1 already exists: choose another name."
  voce kCopiaDentro,
    "La copia non può stare dentro una cartella aperta ($1).",
    "The copy cannot be placed inside an open folder ($1)."
  voce kCopiaNomiUguali,
    "Le cartelle $1 e $2 finirebbero nella stessa cartella della copia.",
    "Folders $1 and $2 would end up in the same folder of the copy."
  voce kCopiaLavoroEsiste,
    "$1 esiste già e non è una copia che l'editor ha lasciato a metà: toglierla o scegliere un altro nome.",
    "$1 already exists and is not a copy left unfinished by the editor: remove it or choose another name."
  voce kCopiaFatta,
    "Copia creata in $1. File copiati: $2. Righe da approvare di nuovo: $3. Decisione registrata: $4.",
    "Copy created in $1. Files copied: $2. Lines back to pending approval: $3. Decision recorded: $4."
  voce kCopiaFattaSenzaRegistro,
    "Copia creata in $1. File copiati: $2. Righe da approvare di nuovo: $3.",
    "Copy created in $1. Files copied: $2. Lines back to pending approval: $3."
  voce kCopiaNonRiuscita,
    "La copia non è riuscita: $1. Non è stato creato niente in $2.",
    "The copy failed: $1. Nothing was created in $2."
  voce kCopiaDecisioneResta,
    "La decisione $1 resta nel registro.",
    "Decision $1 remains in the register."
  voce kComCopia,
    "-- Copia per una nuova progettazione da $1 VERSION $2 ($3): $4",
    "-- Copy for a new design from $1 VERSION $2 ($3): $4"
  voce kComApprovate,
    "-- Righe approvate nell'originale con $1: $2.",
    "-- Lines approved in the original with $1: $2."
  voce kRegCopia,
    "copia per una nuova progettazione di $1 in $2",
    "copy for a new design of $1 into $2"
  voce kCopiaNomeNonValido,
    "Il nome della cartella non è valido: non può essere vuoto, cominciare con un punto, contenere barre o i caratteri < > : \" | ? * o caratteri di controllo.",
    "The folder name is not valid: it cannot be empty, start with a dot, or contain slashes, the characters < > : \" | ? * or control characters."
  voce kCopiaDoveNonCartella,
    "$1 non è una cartella che esiste.",
    "$1 is not an existing folder."
  voce kCopiaNonCopiati,
    "Non copiati, perché bcdd non li legge: $1",
    "Not copied, because bcdd does not read them: $1"
  voce kCopiaFraseStato,
    "La frase non può contenere le parole STATUS, RATIFIED o HYPOTHESIS.",
    "The sentence cannot contain the words STATUS, RATIFIED or HYPOTHESIS."
  voce kCopiaScegliTitolo,
    "Scegli la cartella in cui creare la copia",
    "Choose the folder in which to create the copy"
  voce kCopiaScriviFrase,
    "Scrivere perché si fa la copia, in una frase.",
    "Write why the copy is made, in one sentence."
  voce kCopiaNienteFile,
    "Nelle cartelle aperte non c'è nessun file .csc da copiare.",
    "The open folders contain no .csc files to copy."

proc componi(modello: string, a: openArray[string]): string =
  ## 008:4:1 Sostituzione dei segnaposto in un solo passaggio: il testo inserito non si rilegge.
  var i = 0
  while i < modello.len:
    let c = modello[i]
    if c == '$' and i + 1 < modello.len:
      let d = modello[i + 1]
      if d == '$':
        result.add '$'
        i += 2
        continue
      if d in {'1'..'9'}:
        let k = ord(d) - ord('1')
        if k < a.len: result.add a[k]
        i += 2
        continue
    result.add c
    inc i

proc testoIn*(l: Lingua, k: Chiave, a: varargs[string, `$`]): string =
  componi(if l == lgIt: voci[k].it else: voci[k].en, a)

proc tx*(k: Chiave, a: varargs[string, `$`]): string =
  ## 008:4:2 Il testo della chiave nella lingua corrente.
  testoIn(lingua, k, a)
