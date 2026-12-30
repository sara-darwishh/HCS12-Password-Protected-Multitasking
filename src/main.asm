;======================================================================
; Password-Protected Multitasking on the Freescale MC9S12DT256
; Board: Axiom CSMB12D    Tool: CodeWarrior (absolute assembly)
; COE 324 final project, Lebanese American University
; Team: Ali Zein, Sara Darwish, Fatima Mrad
;======================================================================
              XDEF     Entry                       ; export the entry label
              ABSENTRY Entry                       ; absolute-assembly entry
              INCLUDE  'derivative.inc'            ; register names (PORTB, MCCTL...)
DARK_LIMIT    EQU      $E0                         ; darkness threshold = 224
LAST_FRAME    EQU      24                          ; 25 scroll frames: 0 ... 24
              ORG      RAMEnd-$0100                ; variables live in RAM
Counter       DS.B     1                           ; loop / character counter
Data          DS.B     1                           ; dummy target for SPI reads
TicksLeft     DS.B     1                           ; interrupts left in this phase
LEDPattern    DS.B     1                           ; current PORTB LED pattern
TaskMode      DS.B     1                           ; 0 = shift, 1 = sensor
LdrReading    DS.B     1                           ; last light-sensor sample
StopRequest   DS.B     1                           ; set to 1 only by PB1_ISR
FastLCD       DS.B     1                           ; 1 = short LCD wait (scroll)
ScrollFrame   DS.B     1                           ; scroll window offset
              ORG      $4000                       ; program lives in Flash
Entry         LDS      #RAMEnd+1                   ; stack at the top of RAM
              SEI                                  ; mask interrupts during login
              CLR      Counter                     ; table offset = 0
              CLR      LdrReading                  ; last light reading = 0
              CLR      StopRequest                 ; no PB1 request yet
              CLR      FastLCD                     ; normal (safe) LCD timing
              MOVB     #$00,INTCR                  ; Keep PB1 IRQ disabled during login
              MOVB     #$00,MCCTL                  ; timer OFF until login
              BCLR     DDRP,#$01                   ; PP0 = input
              BCLR     PORTA,#$03                  ; PA0, PA1 start OFF
              BSET     DDRA,#$03                   ; PA0 and PA1 are outputs
              MOVB     #$02,PUCR                   ; pull-ups for the DIP switches
              MOVB     #$F0,PORTB                  ; Onboard LEDs are active low
              MOVB     #$F0,DDRB                   ; PB7-4 LEDs out, PB3-0 DIPs in

; Initialize the SPI interface and the LCD.
              MOVB     #$10,MODRR                  ; route SPI0 to Port M
              MOVB     #$38,DDRM                   ; PM3-PM5 out (SS, MOSI, SCK)
              MOVB     #$52,SPI0CR1                ; SPI on, master, auto SS
              MOVB     #$10,SPI0CR2                ; MODFEN: SS latches the LCD
              MOVB     #$00,SPI0BR                 ; fastest SPI clock
              JSR      DELAY                       ; LCD power-up wait (40 ms)
              LDAA     #$33                        ; wake-up
              JSR      SENDINST                    ; send instruction to LCD
              LDAA     #$32                        ; switch to 4-bit mode
              JSR      SENDINST                    ; send instruction to LCD
              LDAA     #$28                        ; 4-bit, 2 lines, 5x8 dots
              JSR      SENDINST                    ; send instruction to LCD
              LDAA     #$08                        ; display OFF
              JSR      SENDINST                    ; send instruction to LCD
              LDAA     #$01                        ; clear display
              JSR      SENDINST                    ; send instruction to LCD
              LDAA     #$06                        ; cursor moves right
              JSR      SENDINST                    ; send instruction to LCD
              LDAA     #$0E                        ; display ON, cursor ON
              JSR      SENDINST                    ; send instruction to LCD

;======================================================================
; Step 1: password prompt
;======================================================================
              LDAA     #$80                        ; DDRAM $00 = row 1, col 1
              JSR      SENDINST                    ; send instruction to LCD
              LDY      #MSG_T5                     ; Y = base of the table
LINE1         LDAB     Counter                     ; B = offset into table
              LDAA     B,Y                         ; A = MSG_T5[B]  (indexed!)
              JSR      SENDDATA                    ; print the character
              INC      Counter                     ; next offset
              LDAB     Counter                     ; B = Counter
              CMPB     #5                          ; 'Enter' = 5 chars
              BNE      LINE1                       ; loop until B = 5
              LDAA     #$C0                        ; DDRAM $40 = row 2, col 1
              JSR      SENDINST                    ; send instruction to LCD
LINE2         LDAB     Counter                     ; continue from offset 5
              LDAA     B,Y                         ; A = MSG_T5[B]
              JSR      SENDDATA                    ; send character to LCD
              INC      Counter                     ; next offset
              LDAB     Counter                     ; B = Counter
              CMPB     #13                         ; 'Password' ends at 13
              BNE      LINE2                       ; loop until B = 13

;======================================================================
; Steps 2 and 3: check the password and show CORRECT
;======================================================================

; Step 2: Compare the four active-low DIP switches to the password.
CHECKPWD      LDAA     PORTB                       ; read SW3 (PB3-PB0)
              COMA                                 ; active-low -> invert
              ANDA     #$0F                        ; keep the 4 DIP bits
              CMPA     PWD_Q3                      ; compare with saved $0A
              BNE      CHECKPWD                    ; wrong -> keep polling

; Step 3: Light PA0 and display CORRECT.
MATCH         BSET     PORTA,#$01                  ; PA0 LED ON
              LDAA     #$01                        ; clear the LCD
              JSR      SENDINST                    ; send instruction to LCD
              LDAA     #$80                        ; cursor to row 1
              JSR      SENDINST                    ; send instruction to LCD
              LDY      #CORRECT_MSG                ; Y = 'CORRECT'
              CLR      Counter                     ; offset = 0
PRINTOK       LDAB     Counter                     ; B = offset into CORRECT_MSG
              LDAA     B,Y                         ; same indexed print
              JSR      SENDDATA                    ; send character to LCD
              INC      Counter                     ; next offset
              LDAB     Counter                     ; B = Counter
              CMPB     #7                          ; 'CORRECT' = 7 chars
              BNE      PRINTOK                     ; loop until 7 characters
              LDAB     #25                         ; Keep CORRECT visible for about 1 s
CONFIRM_WAIT  JSR      DELAY                       ; 25 x 40 ms
              DECB                                 ; one 40 ms delay done
              BNE      CONFIRM_WAIT                ; repeat 25 times
              LDAA     #$01                        ; Clear LCD before Task 1
              JSR      SENDINST                    ; send instruction to LCD

;======================================================================
; Step 4: analog input, 500 ms timer and PB1 interrupt
;======================================================================

; Initialize the 8-bit ADC and select the AN05 potentiometer.
              MOVB     #$C0,ATD0CTL2               ; ATD power-up, fast flag clear
              MOVB     #$08,ATD0CTL3               ; 1 conversion per sequence
              MOVB     #$80,ATD0CTL4               ; 8-bit resolution
              JSR      DELAY                       ; ATD settle time
              MOVB     #$A5,ATD0CTL5               ; right-just., SCAN, channel AN05
              CLR      TaskMode                    ; start in Task 1
              MOVB     #20,TicksLeft               ; 20 x 500 ms = 10 s
              MOVB     #$7F,LEDPattern             ; PB7 ON first (active-low)

; Step 4: Start the 500 ms timer and enable the PB1 falling-edge IRQ.
STARTMC       MOVB     #$C7,MCCTL                  ; MCZI | MODMC | MCEN, /16
              MOVW     #62500,MCCNT                ; 62500 x 8 us = 500 ms
              BSET     MCCTL,#$08                  ; FLMC: load the counter now
              MOVB     #$80,MCFLG                  ; clear any old MCZF
              MOVB     #$C0,INTCR                  ; IRQ: falling edge + enable
              CLI                                  ; unmask interrupts!

;======================================================================
; Task 1: shifting LEDs, speed set by the potentiometer
;======================================================================
TASK1         TST      StopRequest                 ; PB1 pressed?
              LBNE     SHUTDOWN                    ; -> yes: end the program
              TST      TaskMode                    ; ISR switched phase?
              LBNE     SENSOR_START                ; -> Tasks 2 & 3
              MOVB     LEDPattern,PORTB            ; show the current LED
WAITADC       TST      StopRequest                 ; PB1 pressed?
              LBNE     SHUTDOWN                    ; -> yes: end the program
              TST      TaskMode                    ; ISR switched phase?
              LBNE     SENSOR_START                ; -> Tasks 2 & 3
              BRCLR    ATD0STAT0,#$80,WAITADC      ; wait for SCF (sample ready)
              LDAA     ATD0DR0L                    ; A = pot (0..255)
              LSRA                                 ; /2
              LSRA                                 ; /4
              LSRA                                 ; /8
              LSRA                                 ; /16
              LSRA                                 ; /32 -> 0..7
              INCA                                 ; 1..8
              TAB                                  ; 1 to 8 delay calls per LED position
WAITLED       TST      StopRequest                 ; same safety checks
              LBNE     SHUTDOWN                    ; -> yes: end the program
              TST      TaskMode                    ; ISR switched phase?
              LBNE     SENSOR_START                ; -> Tasks 2 & 3
              JSR      DELAY                       ; 40 ms
              DECB                                 ; one delay done
              BNE      WAITLED                     ; repeat B times
              LDAA     LEDPattern                  ; current pattern
              CMPA     #$EF                        ; last LED (PB4)?
              BEQ      WRAPLED                     ; yes -> wrap around
              SEC                                  ; C = 1 keeps others OFF
              RORA                                 ; $7F -> $BF -> $DF -> $EF
              STAA     LEDPattern                  ; save new pattern
              BRA      TASK1                       ; next step
WRAPLED       MOVB     #$7F,LEDPattern             ; back to PB7
              BRA      TASK1                       ; next LED step

;======================================================================
; Tasks 2 and 3: light sensor, darkness LED and hex display
;======================================================================
SENSOR_START                                       ; entry point of Tasks 2 & 3
              MOVB     #$F0,PORTB                  ; onboard LEDs OFF
              BCLR     PORTA,#$02                  ; PA1 OFF to start
READ_SENSOR   TST      StopRequest                 ; PB1 pressed?
              LBNE     SHUTDOWN                    ; -> yes: end the program
              TST      TaskMode                    ; ISR back to Task 1?
              LBEQ     SHIFT_RESTART               ; -> back to Task 1
              MOVB     #$84,ATD0CTL5               ; single conversion, AN04
SENSOR_WAIT   TST      StopRequest                 ; PB1 pressed?
              LBNE     SHUTDOWN                    ; -> yes: end the program
              TST      TaskMode                    ; ISR switched phase?
              LBEQ     SHIFT_RESTART               ; -> back to Task 1
              BRCLR    ATD0STAT0,#$80,SENSOR_WAIT  ; wait for SCF
              LDAA     ATD0DR0L                    ; A = light sample
              STAA     LdrReading                  ; keep a copy

; Task 2: Use the sample to control the PA1 darkness LED.
              CMPA     #DARK_LIMIT                 ; dark if A >= $E0
              BLO      LIGHT_LED_OFF               ; unsigned lower -> bright
              BSET     PORTA,#$02                  ; PA1 ON (dark)
              BRA      DISPLAY_LDR                 ; skip the OFF branch
LIGHT_LED_OFF                                      ; reading below $E0 (bright)
              BCLR     PORTA,#$02                  ; PA1 OFF (bright)

; Task 3: Display the same sample as two hex digits on row 2.
DISPLAY_LDR   LDAA     #$C0                        ; row 2, col 1
              JSR      SENDINST                    ; send instruction to LCD
              TST      StopRequest                 ; PB1 check between writes
              LBNE     SHUTDOWN                    ; -> yes: end the program
              LDY      #HEX_TABLE                  ; Y = '0123456789ABCDEF'
              LDAB     LdrReading                  ; B = sample
              LSRB                                 ; shift right 4 ...
              LSRB                                 ; shift right
              LSRB                                 ; shift right
              LSRB                                 ; ... B = high nibble
              LDAA     B,Y                         ; ASCII of high digit
              JSR      SENDDATA                    ; send character to LCD
              TST      StopRequest                 ; PB1 pressed?
              LBNE     SHUTDOWN                    ; -> yes: end the program
              LDAB     LdrReading                  ; B = sample again
              ANDB     #$0F                        ; B = low nibble
              LDAA     B,Y                         ; ASCII of low digit
              JSR      SENDDATA                    ; send character to LCD
              JMP      READ_SENSOR                 ; sample again

; Part (c): Blank the reading and return to Task 1.
SHIFT_RESTART                                      ; return path to Task 1
              BCLR     PORTA,#$02                  ; PA1 OFF
              LDAA     #$C0                        ; row 2, col 1
              JSR      SENDINST                    ; send instruction to LCD
              TST      StopRequest                 ; PB1 pressed?
              LBNE     SHUTDOWN                    ; -> yes: end the program
              LDAA     #$20                        ; space
              JSR      SENDDATA                    ; send character to LCD
              TST      StopRequest                 ; PB1 pressed?
              LBNE     SHUTDOWN                    ; -> yes: end the program
              LDAA     #$20                        ; space (blank 2 digits)
              JSR      SENDDATA                    ; send character to LCD
              MOVB     #$A5,ATD0CTL5               ; restart pot scan (AN05)
              MOVB     #$7F,LEDPattern             ; restart at PB7
              JMP      TASK1                       ; restart Task 1

;======================================================================
; Task 4: scrolling end message and power-down
;======================================================================

; Task 4: Clear the LCD after the current LCD write finishes.
SHUTDOWN      SEI                                  ; mask all interrupts
              LDAA     #$01                        ; clear LCD
              JSR      SENDINST                    ; send instruction to LCD
LCD_CLEARED   LDAA     #$0C                        ; Display on, cursor off
              JSR      SENDINST                    ; send instruction to LCD
              MOVB     #1,FastLCD                  ; fast LCD for the scroll
              CLR      ScrollFrame                 ; frame 0

; Poll MCCNT for 200 ms between frames with its interrupt disabled.
              MOVB     #$47,MCCTL                  ; modulus, /16, NO interrupt
              MOVW     #25000,MCCNT                ; 25000 x 8 us = 200 ms
              BSET     MCCTL,#$08                  ; load counter
              MOVB     #$80,MCFLG                  ; clear flag
SCROLL_NEXT   LDAA     #$C0                        ; row 2
              JSR      SENDINST                    ; send instruction to LCD
              LDY      #END_MSG                    ; Y = start of message
              LDAB     ScrollFrame                 ; B = frame number
              LEAY     B,Y                         ; Y = END_MSG + frame
              MOVB     #8,Counter                  ; 8 visible characters
SCROLL_CHAR   LDAA     1,Y+                        ; load char, then Y++
              JSR      SENDDATA                    ; send character to LCD
              DEC      Counter                     ; one char done
              BNE      SCROLL_CHAR                 ; loop for 8 characters
              LDAA     ScrollFrame                 ; current frame
              CMPA     #LAST_FRAME                 ; last frame?
              BEQ      POWER_DOWN                  ; yes -> power down
WAIT_FRAME    BRCLR    MCFLG,#$80,WAIT_FRAME       ; poll: 200 ms elapsed?
              MOVB     #$80,MCFLG                  ; clear MCZF
              INC      ScrollFrame                 ; slide window 1 char
              BRA      SCROLL_NEXT                 ; show the next frame

POWER_DOWN    MOVB     #$00,MCCTL                  ; timer OFF
              MOVB     #$80,MCFLG                  ; clear MCZF
              LDAA     #$08                        ; LCD display off
              JSR      SENDINST                    ; send instruction to LCD
              BCLR     PORTA,#$03                  ; Both breadboard LEDs off
              MOVB     #$F0,PORTB                  ; All four onboard LEDs off
FINISHED      BRA      FINISHED                    ; halt forever

;======================================================================
; LCD driver over SPI0 (4-bit mode)
;======================================================================
SENDSPI       STAA     SPI0DR                      ; start SPI transfer
              BRCLR    SPI0SR,#$20,*               ; wait SPTEF (TX empty)
              MOVB     SPI0DR,Data                 ; dummy reads
              MOVB     SPI0SR,Data                 ; clear the SPI flags
              RTS                                  ; return
SENDINST      TAB                                  ; save byte in B
              RORA                                 ; rotate high nibble
              RORA                                 ; rotate right
              RORA                                 ; rotate right
              RORA                                 ; ... into bits 3-0
              ORAA     #%10000000                  ; E = 1
              ANDA     #%10001111                  ; RS = 0, keep D7-D4
              JSR      SENDSPI                     ; frame 1: E high
              ANDA     #%00001111                  ; E = 0 -> LCD latches
              JSR      SENDSPI                     ; frame 2: E low
              JSR      LCD_WAIT                    ; 40 ms (or fast)
              TBA                                  ; now the low nibble
              ORAA     #%10000000                  ; E = 1
              ANDA     #%10001111                  ; RS = 0, keep D3-D0
              JSR      SENDSPI                     ; frame 3
              ANDA     #%00001111                  ; E = 0 -> LCD latches
              JSR      SENDSPI                     ; frame 4
              JSR      LCD_WAIT                    ; wait (40 ms or fast)
              RTS                                  ; return
SENDDATA      TAB                                  ; save byte in B
              RORA                                 ; rotate high nibble
              RORA                                 ; rotate right
              RORA                                 ; rotate right
              RORA                                 ; ... into bits 3-0
              ORAA     #%11000000                  ; E = 1, RS = 1 (data)
              ANDA     #%11001111                  ; keep D7-D4
              JSR      SENDSPI                     ; frame 1: E high
              ANDA     #%01001111                  ; E = 0, keep RS
              JSR      SENDSPI                     ; frame 2: latch!
              JSR      LCD_WAIT                    ; wait (40 ms or fast)
              TBA                                  ; low nibble
              ORAA     #%11000000                  ; E = 1, RS = 1
              ANDA     #%11001111                  ; keep D3-D0
              JSR      SENDSPI                     ; frame 3
              ANDA     #%01001111                  ; E = 0 -> LCD latches
              JSR      SENDSPI                     ; frame 4: latch!
              JSR      LCD_WAIT                    ; wait (40 ms or fast)
              RTS                                  ; return
LCD_WAIT      TST      FastLCD                     ; scroll mode?
              BEQ      DELAY                       ; no: full 40 ms
              LDX      #100                        ; yes: ~0.2 ms
LCD_SETTLE    DEX                                  ; X = X - 1
              BNE      LCD_SETTLE                  ; loop 100 times
              RTS                                  ; return
DELAY         LDX      #4210                       ; 4210 x 19 cycles = 40 ms
AGAIN         PSHB                                 ; PSHB + PULB = 5 cycles
              PULB                                 ; pull B (3 cycles)
              PSHB                                 ; push B (2 cycles)
              PULB                                 ; pull B (3 cycles)
              PSHB                                 ; push B (2 cycles)
              PULB                                 ; pull B (3 cycles)
              DEX                                  ; loop counter
              BNE      AGAIN                       ; 1 + 3 cycles
              RTS                                  ; return

;======================================================================
; Interrupt service routines
;======================================================================

; PB1 is the only code path that sets StopRequest.
PB1_ISR       MOVB     #$00,INTCR                  ; Disable further PB1 interrupts
              MOVB     #$00,MCCTL                  ; Stop task timer and its interrupt
              MOVB     #1,StopRequest              ; flag for the main loop
              RTI                                  ; main loop sees the flag

; The timer ISR only switches between the two task phases.
MCISR_K7      MOVB     #$80,MCFLG                  ; clear MCZF (write 1)
              DEC      TicksLeft                   ; one more 500 ms gone
              BNE      MCEXIT                      ; phase not over -> leave
              TST      TaskMode                    ; which phase ended?
              BNE      SELECT_SHIFT                ; was Tasks 2 & 3 -> Task 1
              MOVB     #1,TaskMode                 ; -> Tasks 2 & 3
              MOVB     #40,TicksLeft               ; 40 x 500 ms = 20 s
              BRA      MCEXIT                      ; leave the ISR
SELECT_SHIFT                                       ; switch back to Task 1
              CLR      TaskMode                    ; -> Task 1
              MOVB     #20,TicksLeft               ; 20 x 500 ms = 10 s
MCEXIT        RTI                                  ; restore CPU state

;======================================================================
; Constant data
;======================================================================
MSG_T5        DC.B     'EnterPassword'             ; 'Enter' + 'Password' = 13 B
PWD_Q3        DC.B     $0A                         ; password = 10 = %1010
CORRECT_MSG   DC.B     'CORRECT'                   ; shown after the correct password
HEX_TABLE     DC.B     '0123456789ABCDEF'          ; nibble -> ASCII digit
END_MSG       DC.B     '       Program has Ended        '  ; 7 spaces + message + 8 spaces

;======================================================================
; Interrupt vectors
;======================================================================
              ORG      $FFCA                       ; Modulus Down Counter vector
              DC.W     MCISR_K7                    ; address of MCISR_K7
              ORG      $FFF2                       ; IRQ vector (PB1)
              DC.W     PB1_ISR                     ; address of PB1_ISR
              ORG      $FFFE                       ; reset vector
              DC.W     Entry                       ; address of Entry
