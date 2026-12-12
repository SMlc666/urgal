.text
.globl __except_list
.set __except_list, 0
.macro bridge name, dest
.globl \name
\name:
  pushl 16(%esp)
  pushl 16(%esp)
  pushl 16(%esp)
  pushl 16(%esp)
  calll \dest
  addl $16, %esp
  retl $16
.endm
bridge __alldiv, ___divdi3
bridge __allmul, ___muldi3
bridge __allrem, ___moddi3
bridge __aulldiv, ___udivdi3
