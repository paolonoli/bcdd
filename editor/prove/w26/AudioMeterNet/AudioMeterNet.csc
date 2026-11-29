ENTITY AudioMeterNet VERSION 0.1
  PURPOSE "The whole system"
  USES WiFiRadioSignal
  COMPOSED OF
    amplifier : Amplifier
    speakerCabinet : SpeakerCabinet
    raspberryPi : RaspberryPi
    audioBoard : AudioBoard
    microphone : Microphone
    measuringSpeaker : MeasuringSpeaker
END
