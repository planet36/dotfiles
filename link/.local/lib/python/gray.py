# SPDX-FileCopyrightText: Steven Ward
# SPDX-License-Identifier: MPL-2.0

'''
Convert between binary integers and Gray code.
'''

__author__ = 'Steven Ward'
__license__ = 'MPL-2.0'

# https://rosettacode.org/wiki/Gray_code#Python

def bin_to_gray(n : int) -> int:
    '''Convert binary integer to Gray code.'''
    if n < 0:
        raise ValueError(f'Binary integer must not be negative: {n}')
    return n ^ (n >> 1)


def gray_to_bin(n : int) -> int:
    '''Convert Gray code to binary integer.'''
    if n < 0:
        raise ValueError(f'Gray code must not be negative: {n}')
    mask = n
    while (mask := mask >> 1):
        n ^= mask
    return n
