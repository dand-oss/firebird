/*
 *	PROGRAM:	Common class definition
 *	MODULE:		zip.cpp
 *	DESCRIPTION:	ZIP compression library loader.
 *
 *  The contents of this file are subject to the Initial
 *  Developer's Public License Version 1.0 (the "License");
 *  you may not use this file except in compliance with the
 *  License. You may obtain a copy of the License at
 *  http://www.ibphoenix.com/main.nfs?a=ibphoenix&page=ibp_idpl.
 *
 *  Software distributed under the License is distributed AS IS,
 *  WITHOUT WARRANTY OF ANY KIND, either express or implied.
 *  See the License for the specific language governing rights
 *  and limitations under the License.
 *
 *  The Original Code was created by Alexander Peshkoff
 *  for the Firebird Open Source RDBMS project.
 *
 *  Copyright (c) 2012, 2018 Alexander Peshkoff <peshkoff@mail.ru>
 *  and all contributors signed below.
 *
 *  All Rights Reserved.
 *  Contributor(s): ______________________________________.
 */

#include "firebird.h"
#include "../common/classes/alloc.h"
#include "../common/classes/zip.h"

#ifdef HAVE_ZLIB_H

using namespace Firebird;

ZLib::ZLib(Firebird::MemoryPool&)
	// linked against the ported zlib: a missing library fails the load of
	// this module, never a silent fall back to no compression
	: deflateInit_(::deflateInit_),
	  inflateInit_(::inflateInit_),
	  deflate(::deflate),
	  inflate(::inflate),
	  deflateEnd(::deflateEnd),
	  inflateEnd(::inflateEnd)
{
	status[0] = isc_arg_gds;
	status[1] = FB_SUCCESS;
	status[2] = isc_arg_end;
}

void* ZLib::allocFunc(void*, uInt items, uInt size)
{
	try
	{
		return MemoryPool::globalAlloc(items * size ALLOC_ARGS);
	}
	catch (const Exception&)
	{
		return nullptr;
	}
}

void ZLib::freeFunc(void*, void* address)
{
	MemoryPool::globalFree(address);
}

#endif // HAVE_ZLIB_H
